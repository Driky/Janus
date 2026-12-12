defmodule Bot.Discord.Infrastructure.DomainEventStream do
  @moduledoc """
  Reads the domain events the server publishes, from its domain event
  stream `GET /api/domain-events` (server-sent events, see the server's
  README, "Domain event stream"), and hands each one to the configured
  `Bot.Discord.Infrastructure.DomainEventHandler`s through
  `Bot.Discord.Infrastructure.DomainEventDispatcher`, one stream message
  after the other, in the order of the stream.

  It sends the bot's API token as `Authorization: Bearer <token>` and
  `Accept: text/event-stream`, parses the body with
  `Bot.Discord.Infrastructure.ServerSentEvents`, and decodes each message's
  data with `Janus.Client.DomainEvents.decode/1`. The generated client has
  no function for this endpoint: this module is the thin SSE transport the
  design calls for.

  ## Position and checkpoint

  The process keeps the position of the last stream message it dealt
  with, an opaque token the server sends in the SSE `id` field and the
  bot sends back as it got it, never parsing or comparing it. A message
  moves it once it is fully dealt with, whatever happened to it:

  - a domain event, once its handlers ran, whether they succeeded or not,
    unless a critical handler failed (see "Frozen Events");
  - a domain event about a frozen Event, once the server held it back (see
    "Frozen Events");
  - a domain event skipped as already handled (see below);
  - a message with an `id` and no data, which the server sends after rows
    it skipped for good: it is never dispatched;
  - a domain event of a type the client does not know yet (the server deploys
    first), skipped with an info line;
  - a message whose data is not JSON, or not a `DomainEvent` envelope,
    skipped with a warning.

  A message without an `id` keeps the position, as SSE keeps the last ID;
  the server sends one with every message.

  Every reconnect sends the position as `Last-Event-ID`, so the stream
  resumes after it. The server sends only what is past it, and the bot
  never waits for anything in between (a rolled-back append, rows
  skipped, rows its retention deleted).

  The bot keeps nothing on disk: the server holds the position for it, as
  the checkpoint of the consumer `:consumer` (`"bot"`), through
  `:checkpoints` (`Bot.Discord.Infrastructure.StreamCheckpoints`, which
  `ServerClient` implements). So a restart of the bot, or of this process,
  resumes where it stopped:

  - **Load before the first connect.** The process loads the checkpoint
    before it connects, once in its life: the position it loads (or none,
    when the consumer has no checkpoint, and then it reads from the start
    of what the server retains) is the one the first connect sends.
    Until the load succeeds the process does not connect, since reading
    from the start would replay the whole outbox, the very thing the
    checkpoint prevents: each failed load is logged once with its cause
    (a `401` names `SERVER_API_TOKEN`; a `404` says the server serves no
    checkpoints, being older than the bot, or that `SERVER_BASE_URL` is
    wrong) and tried again after the delay a failed connect waits.
    Reconnects resume from the position in memory, as before.
  - **Save after every message.** Once a message moves the position, the
    process saves it, synchronously, before it handles the next message.
    A restart therefore hands on again at most the stream message that
    was in flight: a crash between a handler's effect and its save
    replays that one stream message, which is why handlers stay
    idempotent. Saves are not coalesced within a chunk: a crash mid-chunk
    would replay the chunk's handled stream messages.
  - **A failed save** is logged with its cause and the position, as a
    warning, or as an error when the server refused it (see below), and does
    not stop the stream: the position stays in memory, and the next
    message's save carries a newer one. Should no message come, the process
    saves it again after `:checkpoint_retry`, with one such timer at most,
    which a successful save cancels. A position the server refused (a `4xx`
    other than `408` and `429`, whether the operation lists it or not) is
    not tried again, since it would be refused again: the refusal cancels a
    timer an earlier failure armed, a stop does not send it either, and only
    the next message's save, with a newer position, tries again.
  - **On a graceful stop** (its supervisor shutting it down, as on a
    deploy), the process saves a position whose save failed once more,
    unless the server refused it, within the port's timeout, so the next
    start loses nothing. A crash, any crash (one tied to a stream message,
    the parser's, a timer's), saves nothing on its way out: a crash on a
    stream message may have parked it, the server then saving the
    checkpoint at it, and an older position saved after that would send
    the stream back before it. So a position whose save failed is lost on
    a crash, and the restart hands on again the stream messages after the
    checkpoint, which at-least-once covers.

  ## Deduplication

  The bot may see a domain event twice: the one in flight when it
  stopped, or a replay after a `400` (see below). The process remembers
  the envelope IDs of the domain events it handled recently
  (`Bot.Discord.Infrastructure.RecentEventIds`, at most
  `:recent_event_ids` of them, the oldest forgotten first), and a domain
  event whose envelope ID it holds is not dispatched again, logged at
  debug, while the stream message that carried it still moves the
  position. The envelope ID decides, as the design prescribes, never the
  position: the server sends only the stream messages past
  `Last-Event-ID`, in order, so a filter on the position would skip
  nothing the server sends, while the IDs catch a domain event read
  again while the process still remembers it, as when it reads from the
  start after a `400`. The set is empty after a restart, which is why
  handlers must be idempotent on their own.

  After the server's database is restored from a backup, the Janus admin
  stops the bot first (a running bot would save the position in its
  memory again), restores, lets the server start, clears every
  checkpoint (`Server.Release.reset_consumer_positions/0` on the server)
  and starts the bot right after (a consumer without a checkpoint holds
  nothing back from the server's retention, so a gap could lose old rows
  the bot has not reached), which then reads from the start of the
  outbox: a position from before the restore may point past domain events
  the restored outbox now holds, or sort after them, and resuming from it
  would skip them for good. The server cannot always tell: it folds an outbox
  restored into a new Postgres cluster into transaction 0, which reorders
  the restored history against the positions the old database handed
  out, and clears every checkpoint as it does, and transaction IDs of
  another cluster, or of an earlier point in time of the same one, cannot
  always be told from its own. It answers a `Last-Event-ID`, or refuses a
  checkpoint, whose transaction ID it has not reached with `400`, and the
  bot then reads from the start (see below), but those are safety nets
  for the case it can see, not a replacement for the reset.

  A server rolled back past the checkpoints serves none, nor the reset:
  this process then logs every failed load and does not stream, by
  design. So the Janus admin rolls the bot back first, to a version that
  keeps its position in memory only, which starts with no position and so
  replays the whole outbox once, as the first start of a bot with
  checkpoints does (see below), then the server; a rollback to a
  server that read the outbox by sequence also restarts that bot after
  the server's rollback, so it reads from the start. Rolling forward
  again deploys the server first; after a rollback to a version that read
  by sequence, the Janus admin stops the bot, clears every checkpoint on
  the new server and starts this bot right after, while after any other this
  bot resumes after the checkpoint it saved before the rollback (see
  "Rolling back past the checkpoints" in the server's README).

  The first start of a bot with checkpoints, after one without, loads
  none and replays the whole outbox once. During a deploy the old and the
  new bot overlap until the new one turns healthy: both handle the same
  stream messages and save the one checkpoint, last write wins, so the old
  one's last save can overwrite a newer position, and a restart before
  the new one saves again hands those stream messages on again.

  ## Crashes on a stream message, and replays

  Handling one stream message with a position (decoding it, the
  deduplication, the dispatch and the checkpoint save that follows) runs
  inside a catch. A raise, throw or exit there is a crash of this process
  on that stream message, which a restart meets again at once, since the
  checkpoint was saved just before it. So the process formats it with
  `Bot.Discord.Infrastructure.Crash.format_without_arguments/3` (never
  `Exception.format/3`, which prints arguments that can hold names and the
  API token), reports it with its position through
  `:parked_stream_messages` (`Bot.Discord.Infrastructure.ParkedStreamMessages`,
  which `ServerClient` implements), logs an error naming the position, the
  envelope ID and type when it decoded them, how many crashes the server
  counted and whether it parked the stream message, emits
  `[:bot, :domain_event_stream, :crash]` with `parked` in its metadata,
  waits `:crash_restart_delay` when the server counted the crash or may
  count the next one (the report failed for a reason that may pass: the
  server unreachable, a timeout, a `5xx`, `408` or `429`), and crashes
  with the crash as it came, so its supervisor restarts it. A report the
  server refused for good (the `404` of a server older than the bot, a
  `422`, any other refused `4xx`), or one that raised, gets no delay: the
  server would never count that crash, so the restarts come at once and
  the supervisors give up and stop the bot, rather than leave it up
  without the server's domain events. The report never takes the crash's place:
  one that fails is logged by the port, one that raises is caught here. At
  the third crash in a row at one position the server parks the stream
  message and saves the checkpoint at it, so the restart resumes after it;
  a Janus admin lists, replays or dismisses it on the server. The delay
  keeps `Bot.Discord.Infrastructure.DomainEventStreamSupervisor` from
  giving up meanwhile (see there). A crash outside any stream message, or
  on a message without an `id`, is not reported and restarts the process
  as it always did.

  A replay of a parked stream message arrives as an `event: replay`
  message, with no `id`, whose data holds its position and its envelope.
  The process dispatches it as any stream message, whatever envelope IDs
  it remembers (a Janus admin asked for it), moves no position and saves
  no checkpoint (it is out of the stream's order), and reports the outcome
  through the same port: handled (a failure of a handler that is not
  critical, which the dispatcher catches, included), or failed with why
  when a critical handler failed on it, it cannot be decoded or the replay
  crashed. A replay never crashes the process; a report that fails
  is logged and not tried again; a replay with no data, which the server
  never sends, is skipped with a warning saying so. A message whose SSE
  `event` field is empty, or `message`, is the SSE default message,
  handled as a stream message; `held` and `resumed` concern frozen Events
  (see "Frozen Events"); a message with any other `event` field is
  skipped with a warning.

  ## Frozen Events

  A critical handler (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  has a one-time effect that later handlers depend on, or one that no
  later domain event of the Event would repair, so a failure of one must
  not be moved past: when the dispatcher returns
  `{:critical_failure, error}` for a domain event about an Event (its
  envelope's `event_id`), the process asks the server to freeze that Event
  through `:frozen_events` (`Bot.Discord.Infrastructure.FrozenEvents`,
  which `ServerClient` implements). The server holds the stream message
  back as the head of the frozen Event and saves the checkpoint at it, so
  the process moves its position in memory without saving it again, keeps
  the Event in its memory of frozen Events, and has its status card redrawn
  through the status card edits, as a roster change does, so its
  organizers see its updates are paused. It logs a warning naming the
  Event, the position, the domain event's type and envelope ID, saying
  the server retries it and holds back its later stream messages until
  then: the handlers logged why they failed, and only the stream knows
  the server froze the Event. A critical failure on a domain
  event about no Event (no variant is, so far) cannot freeze anything: it
  is logged as an error and moved past.

  A later stream message about an Event in that memory, or one the server
  sent as `event: held` (an Event frozen for the bot, which a restarted or
  an overlapping bot does not know is frozen, or an early domain event,
  which a domain event of its Event with a lower Event version follows on
  the stream, for which the server freezes the Event for order; the Event
  joins the memory), goes to no handler: the process asks the server to
  hold it back, behind the head, in order, and the server saves the
  checkpoint at it, which the process logs at info, naming the position,
  the domain event's type and envelope ID and the Event. When the
  server answers that the Event is not frozen any more (it resumed
  meanwhile), the process forgets it and handles the stream message as any
  other. A freeze or a hold that fails, however, raises inside the
  stream message's catch: it is a crash on that stream message, reported,
  counted and parked at the third, as any other, since the stream must
  never move past a stream message the server did not record.

  The server, not the bot, retries the head with a growing delay, through
  the replays above, one in flight per frozen Event, so overlapping bots
  never both retry or resume one: a replay a critical handler failed on is
  reported failed, with the error, and the Event stays frozen. Once every
  stream message held back for the Event was handled, or dismissed by a
  Janus admin, the server sends `event: resumed`, with no `id` and data
  naming the Event: the process has its status card redrawn, which nothing
  else would do, moving no position and reporting nothing. It keeps the
  Event in its memory of frozen Events: the notice does not say which
  freeze it ends, and the process may have frozen the Event again since
  the server claimed it, so forgetting it could hand on a later stream
  message of the Event before the new head. An Event that did resume
  stays in the memory until its next stream message, whose hold the
  server answers as not frozen, which costs that one call. The memory of
  frozen Events is lost on a restart, which the server's `event: held`
  covers.

  ## Event versions

  Each domain event about an Event carries its Event version in its
  envelope (`event_version`): the domain events recorded about an Event
  are numbered 1, 2, 3... in the order the Event changed. The server
  restores that order itself, by holding back early domain events (see
  "Frozen Events"), so the bot buffers nothing. The process remembers,
  per Event, the last Event version it dispatched, live or replayed, and
  handled (`Bot.Discord.Infrastructure.RecentEventVersions`, at most
  `:recent_event_versions` Events, the one seen least recently forgotten
  first): a domain event a critical handler failed on does not count, so
  its replay is not taken as late. A domain event whose envelope ID it
  handled is a duplicate, skipped as above. One whose Event version is at
  or below the last dispatched for its Event comes **late** (a parked
  stream message replayed after its successors, or a domain event an
  overlapping bot read before the Event froze): its successors already
  ran, and skipping it would lose its effect, so it is dispatched all the
  same, with a warning naming the Event, both versions, its type,
  envelope ID and position, and `[:bot, :domain_event_stream, :late]`.
  One past the next version expected follows a gap, expected whenever the
  versions between were held back, parked, or handled before a restart:
  it is dispatched, logged at debug. The handlers get the envelope with
  its version. The memory is empty after a restart, and a domain event of
  an Event it does not remember is taken as in order.

  ## Reconnecting

  The connection is made by a process of its own, linked to this one, so
  that this process stays free to notice a stall. It hands over each chunk
  of a `200`'s body and reads the next only once this process acknowledged
  it, after handling its stream messages: the socket is read only as fast as the
  handlers work, so a backlog, such as the whole outbox when the process
  reads from the start, waits in the server and TCP's flow control, not
  in this process's memory. The first chunk logs
  that the stream is connected. Whenever the connection ends, the process
  connects again after a delay:

  - the stream ended (the server shuts it down on every deploy), or broke
    while streaming: the `retry` time the server last sent (`:retry` until
    it sends one; the server sends 3000 ms);
  - a connection that never proved healthy (the server unreachable, an
    error status, a crash, or a `200` that ended before it delivered a
    message or a comment): that delay, doubled for each such failure in a
    row after the first, up to `:max_backoff`. A connection proves healthy,
    and starts the delay over, once it delivers a message (with an `id`, or
    data) or a comment such as the keep-alive: the server sends its `retry`
    with its `200`, before it first reads the outbox, so the `200` and the
    `retry` alone show nothing, and a server whose reads fail for good (a
    missing table) ends every stream right after them;
  - a stall: nothing at all, not even the server's keep-alive comment
    (every 15 seconds), arrived for `:stall_timeout`, counted from the
    connect or from the moment the last chunk was handled. The
    connection is dropped and counts as a failure only if it never
    proved healthy;
  - more than `:max_pending_bytes` without the end of a line or a message:
    the connection is dropped with a warning rather than cut a stream
    message short, and counts as a failure whatever it delivered before, so a
    server that sends it again is backed off from.

  Every delay is at least `:min_delay` and at most `:max_backoff`, and the
  server's `retry` is bounded by `:max_backoff` as it arrives, so a `retry`
  of 0 cannot make a tight loop and a huge one cannot overflow a timer.

  `401` is logged as an error naming `SERVER_API_TOKEN`, and `406`, or a
  `200` whose content type is not `text/event-stream` (parameters and
  letter case aside), as an error naming `SERVER_BASE_URL`: the SSE spec
  fails such a connection, its body is never read, and it counts as a
  failed connect. The process keeps trying, so a fixed configuration
  recovers without a restart. `400` means the server refused the position
  as `Last-Event-ID`: sending it again would be refused again, so the
  process drops it, logs an error saying so, and its next connect reads
  from the start of the outbox (replaying beats losing domain events, and
  the remembered envelope IDs skip what it handled recently). It also clears
  its checkpoint, so a restart before its next save does not load the
  refused position; a failed clear is logged and not tried again, since
  the next save overwrites the checkpoint, and a restart would get the
  same `400` and clear it again. No log line holds the API token, and
  neither does the process's state when inspected, as in a crash report.
  """

  use GenServer

  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.RecentEventIds
  alias Bot.Discord.Infrastructure.RecentEventVersions
  alias Bot.Discord.Infrastructure.ServerSentEvents
  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Bot.Discord.Infrastructure.StreamCheckpoints
  alias Janus.Client.DomainEvents
  alias Janus.Client.Error

  require Logger

  @stream_path "/api/domain-events"

  # Emitted once per crash on a stream message, with whether the server
  # parked it. The server's [:server, :domain_events, :stream_message,
  # :parked] is the one to alert on.
  @crash_event [:bot, :domain_event_stream, :crash]

  # Emitted once per domain event dispatched late, at or below the last
  # Event version dispatched for its Event.
  @late_event [:bot, :domain_event_stream, :late]

  # What report_crash returns for a report that raised, which no client
  # reason can be.
  @report_crashed :report_crashed

  # Enough doublings for a delay of 1 ms to pass any timer's limit
  # (2^32 - 1 ms).
  @max_doublings 32

  @typedoc """
  - `:base_url`: the server's base URL (`SERVER_BASE_URL`).
  - `:api_token`: the bot's API token (`SERVER_API_TOKEN`).
  - `:server_call_timeout`: how long each of the stream's calls to the
    server (its checkpoint, crash and replay reports, freezes and holds)
    may take, in ms, which tests set to outlast a loaded machine; without
    it, `ServerClient.stream_call_timeout/0`.
  - `:handlers`: the `DomainEventHandler` modules each domain event goes to.
  - `:task_supervisor`: the `Task.Supervisor` the handlers run under.
  - `:handler_timeout`: how long each handler may run per domain event, in ms.
  - `:retry`: the reconnect delay until the server sends a `retry`, in ms.
  - `:min_delay`: the shortest reconnect delay, whatever `retry` says, in ms.
  - `:max_backoff`: the cap on the delay after failed connects, in ms.
  - `:stall_timeout`: how long a connection may send nothing, in ms.
  - `:recent_event_ids`: how many handled envelope IDs to remember.
  - `:recent_event_versions`: for how many Events to remember the last
    Event version dispatched.
  - `:max_pending_bytes`: how much of a line or message not yet ended a
    connection may send, in bytes.
  - `:consumer`: the name the server keeps the stream's checkpoint under,
    the bot's API client name, `"bot"`.
  - `:checkpoints`: the `StreamCheckpoints` the checkpoint is kept in.
  - `:checkpoint_retry`: how long after a failed save the stream saves its
    position again, should no message have saved a newer one, in ms.
  - `:parked_stream_messages`: the `ParkedStreamMessages` crashes and
    replays are reported to.
  - `:frozen_events`: the `FrozenEvents` an Event is frozen through, and its
    stream messages held back.
  - `:status_card_edits`: the `StatusCardEdits` that redraw a frozen or
    resumed Event's status card, those running under their module's name
    unless a test gives others.
  - `:crash_restart_delay`: how long the process waits after a crash on a
    stream message before it crashes for good, in ms.
  - `:dispatcher`: a test seam, which only tests set: the module whose
    `dispatch/3` hands a domain event to the handlers,
    `Bot.Discord.Infrastructure.DomainEventDispatcher` unless a test gives
    one that crashes the stream process on a stream message on purpose
    (the dispatcher catches every handler failure, so nothing else in the
    bot crashes it on demand).
  """
  @type option ::
          {:base_url, String.t()}
          | {:api_token, String.t()}
          | {:server_call_timeout, pos_integer()}
          | {:handlers, [module()]}
          | {:task_supervisor, Supervisor.supervisor()}
          | {:handler_timeout, pos_integer()}
          | {:retry, non_neg_integer()}
          | {:min_delay, pos_integer()}
          | {:max_backoff, non_neg_integer()}
          | {:stall_timeout, pos_integer()}
          | {:recent_event_ids, pos_integer()}
          | {:recent_event_versions, pos_integer()}
          | {:max_pending_bytes, pos_integer()}
          | {:consumer, String.t()}
          | {:checkpoints, module()}
          | {:checkpoint_retry, pos_integer()}
          | {:parked_stream_messages, module()}
          | {:frozen_events, module()}
          | {:status_card_edits, GenServer.server()}
          | {:crash_restart_delay, non_neg_integer()}
          | {:dispatcher, module()}

  # A crash report prints the state: the API token stays out of it.
  @derive {Inspect, except: [:api_token]}
  defstruct [
    :base_url,
    :api_token,
    :server_call_timeout,
    :consumer,
    :checkpoints,
    :checkpoint_retry,
    :checkpoint_timer,
    :parked_stream_messages,
    :frozen_events,
    :status_card_edits,
    :crash_restart_delay,
    :dispatch_options,
    :dispatcher,
    :retry,
    :min_delay,
    :max_backoff,
    :stall_timeout,
    :max_pending_bytes,
    :watchdog,
    :connection,
    :parser,
    :position,
    :handled,
    :dispatched_versions,
    frozen: MapSet.new(),
    failures: 0,
    unsaved?: false,
    connected?: false,
    healthy?: false
  ]

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    # The connection process is linked, and its end is a message here.
    Process.flag(:trap_exit, true)

    state = %__MODULE__{
      base_url: Keyword.fetch!(options, :base_url),
      api_token: Keyword.fetch!(options, :api_token),
      server_call_timeout: Keyword.get(options, :server_call_timeout),
      consumer: Keyword.fetch!(options, :consumer),
      checkpoints: Keyword.fetch!(options, :checkpoints),
      checkpoint_retry: Keyword.fetch!(options, :checkpoint_retry),
      parked_stream_messages: Keyword.fetch!(options, :parked_stream_messages),
      frozen_events: Keyword.fetch!(options, :frozen_events),
      status_card_edits: Keyword.get(options, :status_card_edits, StatusCardEdits),
      crash_restart_delay: Keyword.fetch!(options, :crash_restart_delay),
      dispatcher: Keyword.get(options, :dispatcher, DomainEventDispatcher),
      dispatch_options: [
        handlers: Keyword.fetch!(options, :handlers),
        task_supervisor: Keyword.fetch!(options, :task_supervisor),
        timeout: Keyword.fetch!(options, :handler_timeout)
      ],
      retry: Keyword.fetch!(options, :retry),
      min_delay: Keyword.fetch!(options, :min_delay),
      max_backoff: Keyword.fetch!(options, :max_backoff),
      stall_timeout: Keyword.fetch!(options, :stall_timeout),
      max_pending_bytes: Keyword.fetch!(options, :max_pending_bytes),
      handled: RecentEventIds.new(Keyword.fetch!(options, :recent_event_ids)),
      dispatched_versions:
        RecentEventVersions.new(Keyword.fetch!(options, :recent_event_versions))
    }

    {:ok, state, {:continue, :load}}
  end

  @impl GenServer
  def handle_continue(:load, state) do
    case state.checkpoints.load_stream_checkpoint(state.consumer, connection(state)) do
      {:ok, position} ->
        {:noreply, %{state | position: position, failures: 0}, {:continue, :connect}}

      # The port logged why. Reading from the start instead would replay
      # the whole outbox: the load is tried again, backed off as a failed
      # connect is.
      {:error, _reason} ->
        failures = state.failures + 1
        delay = reconnect_delay(state, failures)

        Logger.info(
          "Loading the domain event stream's checkpoint from #{state.base_url} again in " <>
            "#{delay} ms; the stream does not connect before it loaded."
        )

        _timer = Process.send_after(self(), :load, delay)
        {:noreply, %{state | failures: failures}}
    end
  end

  def handle_continue(:connect, state) do
    request = request(state, self())
    connection = spawn_link(fn -> read(request) end)

    state = %{
      state
      | connection: connection,
        connected?: false,
        healthy?: false,
        parser: ServerSentEvents.new(state.max_pending_bytes)
    }

    {:noreply, rearm_watchdog(state)}
  end

  # A chunk of a 200's body. The connection reads no more of the socket
  # until the chunk is acknowledged, once its stream messages were handled,
  # so the stall timer starts over from then: the time the handlers took is
  # no silence from the server, and a timer that fired meanwhile is stale.
  @impl GenServer
  def handle_info({:data, connection, ack, chunk}, %{connection: connection} = state) do
    state = note_connected(state)

    case ServerSentEvents.parse(state.parser, chunk) do
      {:error, :too_large} ->
        {:noreply, drop_too_large(state)}

      {items, parser} ->
        healthy? = state.healthy? or Enum.any?(items, &shows_health?/1)
        state = Enum.reduce(items, %{state | parser: parser, healthy?: healthy?}, &handle_item/2)
        send(connection, {:ack, ack})
        {:noreply, rearm_watchdog(state)}
    end
  end

  def handle_info({:stalled, token}, %{watchdog: {token, _timer}} = state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} sent nothing for #{state.stall_timeout} ms, " <>
        "so the bot dropped the connection."
    )

    Process.exit(state.connection, :kill)
    {:noreply, %{state | watchdog: nil}}
  end

  # A watchdog rearmed or dropped since its timer fired.
  def handle_info({:stalled, _token}, state), do: {:noreply, state}

  def handle_info({:EXIT, connection, reason}, %{connection: connection} = state) do
    log_end(reason, state)
    failures = if state.healthy?, do: 0, else: state.failures + 1
    delay = reconnect_delay(state, failures)

    Logger.info("Reconnecting to the domain event stream at #{state.base_url} in #{delay} ms.")

    _timer = Process.send_after(self(), :reconnect, delay)
    state = %{disarm_watchdog(state) | connection: nil, failures: failures}
    {:noreply, position_after(reason, state)}
  end

  def handle_info(:reconnect, state), do: {:noreply, state, {:continue, :connect}}

  def handle_info(:load, state), do: {:noreply, state, {:continue, :load}}

  # No message saved a newer position since a save failed.
  def handle_info({:save_checkpoint, token}, %{checkpoint_timer: {token, _timer}} = state),
    do: {:noreply, save_checkpoint(%{state | checkpoint_timer: nil})}

  # A retry cancelled since its timer fired.
  def handle_info({:save_checkpoint, _token}, state), do: {:noreply, state}

  # Nothing sends anything else today. A crash would restart the process,
  # which then reloads its checkpoint and replays what it had not saved, so
  # a stray message is only noted.
  def handle_info(message, state) do
    Logger.debug(
      "The domain event stream ignored an unexpected message: " <>
        inspect(message, limit: 10, printable_limit: 100)
    )

    {:noreply, state}
  end

  # On a graceful stop, as on a deploy, a position whose save failed, and
  # which the server did not refuse, is saved once more, so the next start
  # resumes after it. The process traps exits, so its supervisor's shutdown
  # gets here; the save gives up within the port's timeout, within the
  # worker's shutdown time (see DomainEventStreamSupervisor). A crash gets
  # here too, with the state from before the stream message it crashed on:
  # the server may have parked that stream message and saved the checkpoint
  # at it, so an older position is not saved over it. Any crash, not only
  # one tied to a stream message, so drops an unsaved position: telling
  # them apart is not worth the risk, since the restart hands on again the
  # stream messages after the checkpoint, which at-least-once covers.
  @impl GenServer
  def terminate(reason, %{unsaved?: true} = state) do
    _saved = if graceful?(reason), do: save_checkpoint(state)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  defp graceful?(:normal), do: true
  defp graceful?(:shutdown), do: true
  defp graceful?({:shutdown, _reason}), do: true
  defp graceful?(_crash), do: false

  # A line or message that never ends would grow the parser without bound, and
  # cutting it short would hand on a truncated stream message: the connection is
  # dropped, and the next one reads it again from the position. A server that
  # sends it again would be reconnected to at once, so the drop counts as a
  # failed connect, whatever the connection delivered before.
  defp drop_too_large(state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} sent more than " <>
        "#{state.max_pending_bytes} bytes without ending a message, so the bot dropped " <>
        "the connection."
    )

    Process.exit(state.connection, :kill)
    %{disarm_watchdog(state) | healthy?: false}
  end

  # The server sends its retry with its 200, before it first reads the
  # outbox; a message or a keep-alive comment shows the reads work.
  defp shows_health?({:retry, _retry}), do: false
  defp shows_health?(_item), do: true

  # A comment, such as the server's keep-alive, carries nothing to handle.
  defp handle_item(:comment, state), do: state

  # Bounded at once, so no value the server sends can overflow a timer.
  defp handle_item({:retry, retry}, state), do: %{state | retry: min(retry, state.max_backoff)}

  # Under SSE an empty `event` field, or `event: message`, names the default
  # message, as no `event` field does.
  defp handle_item({:message, event, id, data}, state) when event in ["", "message"],
    do: handle_item({:message, nil, id, data}, state)

  # No data: the server moves the position past rows it skipped.
  defp handle_item({:message, nil = _event, position, nil = _data}, state)
       when is_binary(position),
       do: tied_to(position, :undecoded, state, fn -> move_position(state, position) end)

  # The server sends an id with every message: one without is handled as
  # before, and a crash on it is no stream message's to report.
  defp handle_item({:message, nil = _event, nil = position, data}, state) when is_binary(data),
    do: deal_with(decode(data), position, state)

  defp handle_item({:message, nil = _event, position, data}, state) when is_binary(data) do
    decoded = tied_to(position, :undecoded, state, fn -> decode(data) end)
    tied_to(position, decoded, state, fn -> deal_with(decoded, position, state) end)
  end

  # A stream message about an Event frozen for the bot, which the server
  # marks so that a bot that does not know the Event is frozen (it
  # restarted, or it overlaps the one that froze it) holds it back: the
  # Event is frozen from now on, and the stream message is handled as one
  # about an Event the stream froze itself.
  defp handle_item({:message, "held", position, data}, state)
       when is_binary(position) and is_binary(data) do
    decoded = tied_to(position, :undecoded, state, fn -> decode(data) end)

    tied_to(position, decoded, state, fn -> deal_with(decoded, position, held(decoded, state)) end)
  end

  # The server always sends a held message's position and envelope.
  defp handle_item({:message, "held", _position, _data}, state) do
    Logger.warning(
      "Skipped a held message of the domain event stream: the server sent it without its " <>
        "position or its data."
    )

    state
  end

  # A frozen Event resumed: every stream message held back for it was
  # handled or dismissed. Nothing else would redraw it, so its status card
  # is. The notice does not say which freeze it ends, and the stream may
  # have frozen the Event again since the server claimed it, so the Event
  # stays in the memory of frozen Events: the next hold of it, answered
  # not_frozen, drops it. It moves no position and reports nothing, and
  # never crashes the process.
  defp handle_item({:message, "resumed", _id, data}, state) when is_binary(data) do
    case JSON.decode(data) do
      {:ok, %{"event_id" => event_id}} when is_binary(event_id) ->
        Logger.info("Event #{event_id} resumed: the stream hands on its domain events again.")
        :ok = redraw(event_id, state)
        state

      _not_a_notice ->
        Logger.warning(
          "Skipped a resumed message of the domain event stream whose data is not a " <>
            "FrozenEventResumeNotice."
        )

        state
    end
  end

  # A replay of a parked stream message, which a Janus admin asked for:
  # out of the stream's order, so it moves no position and saves no
  # checkpoint, and it never crashes the process.
  defp handle_item({:message, "replay", _id, data}, state) when is_binary(data),
    do: replay(data, state)

  # The server always sends a replay's position and envelope: without them
  # there is nothing to dispatch, nor a position to report an outcome at.
  # A replay moves no position, even should it carry an id.
  defp handle_item({:message, "replay", _id, nil = _data}, state) do
    Logger.warning(
      "Skipped a replay message of the domain event stream: the server sent a replay with " <>
        "no data."
    )

    state
  end

  # A kind of message a later server may send: skipped, as a domain event
  # type the bot does not know is.
  defp handle_item({:message, event, _id, _data}, state) do
    Logger.warning(
      "Skipped a message of the domain event stream whose event is #{event}, which this " <>
        "bot does not know."
    )

    state
  end

  defp replay(data, state) do
    case JSON.decode(data) do
      {:ok, %{"position" => position, "replay" => replay, "domain_event" => envelope}}
      when is_binary(position) and is_integer(replay) and replay > 0 ->
        {outcome, state} = replay_outcome(envelope, position, state)
        :ok = report_replay(position, replay, outcome, state)
        state

      _not_a_replay ->
        Logger.error(
          "Ignored a replay message of the domain event stream whose data is not a " <>
            "ParkedStreamMessageReplay, so its outcome cannot be reported."
        )

        state
    end
  end

  # The envelope IDs the process remembers do not skip a replay: it was
  # asked for. A failure of a handler that is not critical is caught by the
  # dispatcher, as on the stream, so the replay is handled; a critical
  # one's makes it failed, so a frozen Event stays frozen and its head is
  # retried. A replay handled counts as dispatched for its Event, and one
  # at or below the last Event version dispatched for its Event (a parked
  # stream message replayed after its successors) is late, as on the
  # stream.
  defp replay_outcome(envelope, position, state) do
    case decode_envelope(envelope) do
      {:ok, event} ->
        :ok = check_version(event, position, state)

        case state.dispatcher.dispatch(event, position, state.dispatch_options) do
          :ok -> {:handled, dispatched(state, event)}
          {:critical_failure, error} -> {{:failed, error}, state}
        end

      {:unknown_type, _envelope_id, type} ->
        {{:failed, "the replay is of type #{type}, which this bot does not know yet"}, state}

      {:invalid, reason} ->
        {{:failed, "the replay is not a DomainEvent envelope: #{why_invalid(reason)}"}, state}
    end
  catch
    kind, reason ->
      {{:failed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}, state}
  end

  defp report_replay(position, replay, {:failed, error} = outcome, state) do
    Logger.error(
      "Replay #{replay} of the parked stream message at position #{position} failed: " <>
        "#{error}. The server opens it again, for a Janus admin to replay again or dismiss."
    )

    send_replay_report(position, replay, outcome, state)
  end

  defp report_replay(position, replay, :handled = outcome, state) do
    Logger.info("Replayed the parked stream message at position #{position} (replay #{replay}).")
    send_replay_report(position, replay, outcome, state)
  end

  # The port logs a report that failed: it is not tried again, and the
  # server's record stays replaying, which its listing shows.
  defp send_replay_report(position, replay, outcome, state) do
    _reported =
      state.parked_stream_messages.report_replay(
        state.consumer,
        position,
        replay,
        outcome,
        connection(state)
      )

    :ok
  catch
    kind, reason ->
      Logger.error(
        "Reporting the outcome of the replay at position #{position} crashed: " <>
          Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      )
  end

  defp deal_with(decoded, position, state) do
    case decoded do
      {:ok, event} ->
        handle_event(event, position, state)

      skipped ->
        skip(skipped, position, state)
    end
  end

  defp skip(skipped, position, state) do
    state =
      case skipped do
        {:unknown_type, envelope_id, type} ->
          Logger.info(
            "Skipped the domain event #{envelope_id} (position #{position}) of type " <>
              "#{type}, which this bot does not know yet."
          )

          state

        {:invalid, reason} ->
          Logger.warning(
            "Skipped the message at position #{position} of the domain event stream: its data " <>
              "is not a DomainEvent envelope: #{why_invalid(reason)}"
          )

          state
      end

    move_position(state, position)
  end

  # The handling of one stream message with a position (decode, dedup,
  # dispatch, and the checkpoint save that follows) runs inside this catch:
  # a crash there is the stream message's, which the server counts.
  defp tied_to(position, decoded, state, handle) do
    handle.()
  catch
    kind, reason -> crash_on(position, decoded, state, {kind, reason, __STACKTRACE__})
  end

  # Reports the crash, then crashes with it as it came, so the supervisor
  # restarts the process.
  @spec crash_on(
          String.t(),
          term(),
          %__MODULE__{},
          {Exception.kind(), term(), Exception.stacktrace()}
        ) ::
          no_return()
  defp crash_on(position, decoded, state, {kind, reason, stacktrace}) do
    error = Crash.format_without_arguments(kind, reason, stacktrace)
    report = report_crash(position, error, state)

    Logger.error(
      "The domain event stream crashed on the stream message at position #{position}" <>
        "#{stream_message(decoded)}: #{crash_outcome(report, state)}. #{error}"
    )

    :telemetry.execute(
      @crash_event,
      %{count: 1},
      crash_metadata(position, decoded, report, state)
    )

    Process.sleep(restart_delay(report, state))
    :erlang.raise(kind, reason, stacktrace)
  end

  # Spaces the restarts out while the server counts the crashes, or may
  # count the next one (it was away, timed out or asked to try later), so
  # the stream supervisor never gives up while the server parks: see
  # DomainEventStreamSupervisor. A report the server refused for good, or
  # one that raised, would fail again at every restart: the stream message
  # is never parked, so the restarts come at once and the supervisor gives
  # up, rather than leave the bot up without the server's domain events.
  defp restart_delay({:ok, _crash_report}, state), do: state.crash_restart_delay
  defp restart_delay({:error, @report_crashed}, _state), do: 0

  defp restart_delay({:error, reason}, state) do
    if StreamCheckpoints.refused?(reason), do: 0, else: state.crash_restart_delay
  end

  # The envelope ID and type are nil when the crash came before the stream
  # message was decoded; crashes is nil when the server could not count it.
  defp crash_metadata(position, decoded, report, state) do
    {envelope_id, type} =
      case decoded do
        {:ok, event} -> {event.id, event.type}
        {:unknown_type, envelope_id, type} -> {envelope_id, type}
        _undecoded -> {nil, nil}
      end

    {crashes, parked} =
      case report do
        {:ok, %{crashes: crashes, parked: parked}} -> {crashes, parked}
        {:error, _reason} -> {nil, false}
      end

    %{
      consumer: state.consumer,
      position: position,
      envelope_id: envelope_id,
      type: type,
      crashes: crashes,
      parked: parked
    }
  end

  # What the stream message is, once it was decoded far enough to say.
  defp stream_message({:ok, event}), do: " (#{event.type}, envelope ID #{event.id})"

  defp stream_message({:unknown_type, envelope_id, type}),
    do: " (#{type}, envelope ID #{envelope_id})"

  defp stream_message(_undecoded), do: ""

  defp crash_outcome({:ok, %{parked: true, crashes: crashes}}, state) do
    "the server counted #{crashes} crashes in a row there and parked it: the stream moves " <>
      "past it on its restart; list, replay or dismiss it with bin/server eval on the server " <>
      ~s|('Server.Release.parked_stream_messages("#{state.consumer}")')|
  end

  defp crash_outcome({:ok, %{parked: false, crashes: crashes}}, _state) do
    "the server counted #{crashes} #{if crashes == 1, do: "crash", else: "crashes"} in a row " <>
      "there, so the stream restarts and meets it again"
  end

  defp crash_outcome({:error, _reason}, _state),
    do: "the server could not count it, so the stream restarts and meets it again"

  # The port logs a report that failed; one that raises is caught here, so
  # it never takes the place of the crash it reports.
  defp report_crash(position, error, state) do
    state.parked_stream_messages.report_stream_crash(
      state.consumer,
      position,
      error,
      connection(state)
    )
  catch
    kind, reason ->
      Logger.error(
        "Reporting the crash of the domain event stream at position #{position} crashed: " <>
          Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      )

      {:error, @report_crashed}
  end

  # The value that did not match can be the whole envelope or its whole
  # payload: only its type is logged, after where it is and what was
  # expected there, which come from the schema.
  defp why_invalid(%Error{
         reason: :invalid_body,
         details: %{path: path, expected: expected, got: got}
       }) do
    got_shape = Crash.shape(got)
    "invalid_body at #{inspect(path)}, expected #{inspect(expected)}, got #{got_shape}"
  end

  # Any other mismatch the client reports: its reason, without the details.
  defp why_invalid(%Error{reason: reason}), do: inspect(reason)

  # The JSON parser's error quotes the bytes it could not read, which are
  # part of the data: only what went wrong and where is logged.
  defp why_invalid({error, offset}), do: "it is not JSON (#{error} at byte #{offset})"
  defp why_invalid({error, offset, _bytes}), do: "it is not JSON (#{error} at byte #{offset})"

  # A message without an ID keeps the position, as SSE keeps the last ID.
  # Any other is dealt with once it gets here, so its position is saved as
  # the checkpoint before the next message is handled.
  defp move_position(state, nil = _position), do: state

  defp move_position(state, position), do: save_checkpoint(%{state | position: position})

  # Saves the position as the checkpoint, synchronously, so a restart
  # resumes after it. The port logged a failed save: the position stays in
  # memory, the next message's save carries a newer one, and should none
  # come, the stream saves it again after `:checkpoint_retry`, with one
  # timer at most, unless the server refused it.
  defp save_checkpoint(state) do
    case state.checkpoints.save_stream_checkpoint(
           state.consumer,
           state.position,
           connection(state)
         ) do
      :ok -> %{cancel_checkpoint_retry(state) | unsaved?: false}
      {:error, reason} -> after_failed_save(state, reason)
    end
  end

  # A refused save (another database's position, a consumer not the
  # bot's, a malformed position, a server that serves no checkpoints)
  # would be refused again: neither the retry a failure before it armed
  # nor a stop sends it again, as each would only log the same error. Only
  # the next message's save, with a newer position, tries again. A 408 or
  # a 429 asks to try later, and the server away (unreachable, a timeout,
  # a 5xx) may be back by then.
  defp after_failed_save(state, reason) do
    if StreamCheckpoints.refused?(reason),
      do: %{cancel_checkpoint_retry(state) | unsaved?: false},
      else: arm_checkpoint_retry(%{state | unsaved?: true})
  end

  defp arm_checkpoint_retry(%{checkpoint_timer: nil} = state) do
    token = make_ref()
    timer = Process.send_after(self(), {:save_checkpoint, token}, state.checkpoint_retry)
    %{state | checkpoint_timer: {token, timer}}
  end

  defp arm_checkpoint_retry(state), do: state

  # The token tells a timer that fired before it was cancelled, its message
  # already queued, from the current one.
  defp cancel_checkpoint_retry(%{checkpoint_timer: nil} = state), do: state

  defp cancel_checkpoint_retry(%{checkpoint_timer: {_token, timer}} = state) do
    _remaining = Process.cancel_timer(timer)
    %{state | checkpoint_timer: nil}
  end

  defp decode(data) do
    case JSON.decode(data) do
      {:ok, envelope} -> decode_envelope(envelope)
      {:error, reason} -> {:invalid, reason}
    end
  end

  defp decode_envelope(envelope) do
    case DomainEvents.decode(envelope) do
      {:ok, event} ->
        {:ok, event}

      {:error, %Error{reason: :unknown_event_type, details: %{type: type}}} ->
        {:unknown_type, envelope_id(envelope), type}

      {:error, error} ->
        {:invalid, error}
    end
  end

  # An envelope of an unknown type is a JSON object, but its ID may be
  # anything: the log line shows it as it is.
  defp envelope_id(%{"id" => id}) when is_binary(id), do: id
  defp envelope_id(envelope), do: inspect(envelope["id"])

  # Moves the position itself: by a save, or, once the server saved the
  # checkpoint itself (a freeze), in memory only.
  defp handle_event(event, position, state) do
    if RecentEventIds.member?(state.handled, event.id) do
      Logger.debug(
        "Skipped the domain event #{event.id} (position #{position}), " <>
          "which this bot handled already."
      )

      move_position(state, position)
    else
      event_id = about_event(event)

      if event_id != nil and MapSet.member?(state.frozen, event_id),
        do: hold(event, event_id, position, state),
        else: dispatch_event(event, position, state)
    end
  end

  # The Event is frozen: the server holds the stream message back behind
  # its head and saves the checkpoint at it. A failed call raises, inside
  # the stream message's catch, as a failed freeze does.
  defp hold(event, event_id, position, state) do
    case state.frozen_events.hold_stream_message(
           state.consumer,
           position,
           event_id,
           connection(state)
         ) do
      {:ok, :held} ->
        Logger.info(
          "Held back the stream message at position #{position} (#{event.type}, envelope ID " <>
            "#{event.id}) of frozen Event #{event_id}: the server hands it on once the Event's " <>
            "earlier stream messages are handled."
        )

        moved_by_server(state, position)

      # It resumed since the stream learnt it was frozen.
      {:ok, :not_frozen} ->
        dispatch_event(event, position, %{state | frozen: MapSet.delete(state.frozen, event_id)})

      {:error, reason} ->
        raise "the server did not hold back the stream message about Event #{event_id}: " <>
                inspect(reason)
    end
  end

  defp dispatch_event(event, position, state) do
    :ok = check_version(event, position, state)

    case state.dispatcher.dispatch(event, position, state.dispatch_options) do
      :ok ->
        state |> remember(event) |> dispatched(event) |> move_position(position)

      {:critical_failure, error} ->
        freeze(event, position, error, state)
    end
  end

  defp remember(state, event), do: %{state | handled: RecentEventIds.put(state.handled, event.id)}

  # A domain event whose Event version is at or below the last one this
  # process dispatched for its Event comes late: its successors ran
  # already, and skipping it would lose its effect, so it is dispatched
  # all the same, with a warning. One past the next version expected
  # follows a gap, expected whenever the versions between were held back,
  # parked, or handled before a restart: logged at debug. A domain event
  # about no Event, or of an Event the process does not remember, has
  # nothing to compare with.
  defp check_version(event, position, state) do
    with event_id when event_id != nil <- about_event(event),
         event_version when event_version != nil <- Map.get(event, :event_version),
         last when last != nil <- RecentEventVersions.last(state.dispatched_versions, event_id) do
      cond do
        event_version <= last -> warn_late(event, event_id, last, position, state)
        event_version > last + 1 -> log_gap(event, event_id, last, position)
        true -> :ok
      end
    else
      _nothing_to_compare -> :ok
    end
  end

  defp warn_late(event, event_id, last, position, state) do
    Logger.warning(
      "Dispatched the domain event #{event.id} (#{event.type}, position #{position}) late: " <>
        "it carries Event version #{event.event_version} of Event #{event_id}, which this bot " <>
        "dispatched up to version #{last} already. Its successors ran before it."
    )

    :telemetry.execute(@late_event, %{count: 1}, %{
      consumer: state.consumer,
      event_id: event_id,
      event_version: event.event_version,
      last_version: last,
      type: event.type,
      envelope_id: event.id,
      position: position
    })
  end

  defp log_gap(event, event_id, last, position) do
    expected = last + 1

    Logger.debug(
      "Dispatched the domain event #{event.id} (#{event.type}, position #{position}) after a " <>
        "gap: it carries Event version #{event.event_version} of Event #{event_id}, past " <>
        "version #{expected}, the next after the last this bot dispatched. The versions " <>
        "between were held back, parked, or handled before a restart."
    )
  end

  # Only a domain event handled counts as dispatched: one a critical
  # handler failed on is handed on again, in its turn, by the server.
  defp dispatched(state, event) do
    case {about_event(event), Map.get(event, :event_version)} do
      {event_id, event_version} when event_id != nil and event_version != nil ->
        %{
          state
          | dispatched_versions:
              RecentEventVersions.put(state.dispatched_versions, event_id, event_version)
        }

      _about_no_event ->
        state
    end
  end

  # The server freezes the Event, holding back this stream message and
  # every later one about it, and saves the checkpoint at it. A failed call
  # raises, inside the stream message's catch: the stream must never move
  # past a stream message the server did not record.
  defp freeze(event, position, error, state),
    do: freeze(event, about_event(event), position, error, state)

  # Only a domain event about an Event can hold back what follows: one about
  # no Event (no variant is, so far) is moved past, as any failure was
  # before critical handlers.
  defp freeze(event, nil = _event_id, position, _error, state) do
    Logger.error(
      "A critical handler failed on #{event.type} #{event.id} (position #{position}), which " <>
        "is about no Event, so no Event can be frozen: the stream moves past it, and the " <>
        "handler's effect is lost."
    )

    state |> remember(event) |> move_position(position)
  end

  defp freeze(event, event_id, position, error, state) do
    case state.frozen_events.freeze_event(
           state.consumer,
           position,
           event_id,
           error,
           connection(state)
         ) do
      :ok ->
        Logger.warning(
          "The server froze Event #{event_id} at position #{position} (#{event.type}, " <>
            "envelope ID #{event.id}): a critical handler failed on it. The server retries it " <>
            "with a growing delay, and holds back the Event's later stream messages until then."
        )

        :ok = redraw(event_id, state)
        moved_by_server(%{state | frozen: MapSet.put(state.frozen, event_id)}, position)

      {:error, reason} ->
        raise "the server did not freeze Event #{event_id}: #{inspect(reason)}"
    end
  end

  defp held({:ok, event}, state) do
    case about_event(event) do
      nil -> state
      event_id -> %{state | frozen: MapSet.put(state.frozen, event_id)}
    end
  end

  defp held(_undecoded, state), do: state

  # The status card says whether the Event is frozen: nothing else would
  # redraw it now, so the status card edits do, as for a roster change,
  # converging with the other redraws.
  defp redraw(event_id, state), do: StatusCardEdits.mark(state.status_card_edits, event_id)

  # The Event a domain event is about, named at envelope level.
  defp about_event(event), do: Map.get(event, :event_id)

  # The server saved the checkpoint at the position itself: it moves in
  # memory, and a save that failed before is no longer worth trying.
  defp moved_by_server(state, position),
    do: %{cancel_checkpoint_retry(state) | position: position, unsaved?: false}

  # The server refused the position the bot sent: sending it again would be
  # refused again, so the next connect reads from the start of the outbox,
  # and the checkpoint is cleared, so a restart before the next save does
  # not load the refused position. A failed reset is logged by the port and
  # not tried again: the next save overwrites the checkpoint, and a restart
  # would get the same 400 and clear it again.
  defp position_after({:shutdown, {:status, 400}}, state) do
    _reset = state.checkpoints.reset_stream_checkpoint(state.consumer, connection(state))
    %{cancel_checkpoint_retry(state) | position: nil, unsaved?: false}
  end

  defp position_after(_reason, state), do: state

  # Restarts the stall timer: each message from the connection shows it is
  # alive. The token tells a timer that fired before it was cancelled, its
  # message already queued, from the current one.
  defp rearm_watchdog(state) do
    state = disarm_watchdog(state)
    token = make_ref()
    timer = Process.send_after(self(), {:stalled, token}, state.stall_timeout)
    %{state | watchdog: {token, timer}}
  end

  defp disarm_watchdog(%{watchdog: nil} = state), do: state

  defp disarm_watchdog(%{watchdog: {_token, timer}} = state) do
    _remaining = Process.cancel_timer(timer)
    %{state | watchdog: nil}
  end

  # The server's retry time after a connection that worked, or the minimum
  # delay should the retry be below it, doubled for each failed connect in a
  # row after the first, never more than the cap; the minimum delay wins
  # should it exceed the cap. The base is raised to the minimum before it
  # doubles, so a retry of 0 still backs off. The doublings stop at
  # `@max_doublings`, past which even a 1 ms delay is over any cap a timer
  # can hold, so a long outage does not compute ever larger powers of two.
  defp reconnect_delay(state, failures) do
    doublings = min(max(failures - 1, 0), @max_doublings)

    (max(state.retry, state.min_delay) * Integer.pow(2, doublings))
    |> min(state.max_backoff)
    |> max(state.min_delay)
  end

  defp log_end(:normal, state),
    do: Logger.info("The server ended the domain event stream at #{state.base_url}.")

  defp log_end({:shutdown, {:status, 401}}, state) do
    Logger.error(
      "The server rejected the bot's API token (401) on the domain event stream at " <>
        "#{state.base_url}; check SERVER_API_TOKEN."
    )
  end

  defp log_end({:shutdown, {:status, 406}}, state) do
    Logger.error(
      "The server at #{state.base_url} answered 406 to the domain event stream: it does not " <>
        "serve text/event-stream there; check that SERVER_BASE_URL is the Janus server."
    )
  end

  defp log_end({:shutdown, {:status, 400}}, state) do
    Logger.error(
      "The server at #{state.base_url} answered 400 to the domain event stream: it refused " <>
        "the Last-Event-ID the bot sent (#{state.position || "none"}), so the bot reads from " <>
        "the start of the outbox on its next connect."
    )
  end

  defp log_end({:shutdown, {:content_type, content_type}}, state) do
    Logger.error(
      "The server at #{state.base_url} answered the domain event stream with " <>
        "#{content_type || "no content type"}, not text/event-stream; check that " <>
        "SERVER_BASE_URL is the Janus server."
    )
  end

  defp log_end({:shutdown, {:status, status}}, state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} failed: the server answered with " <>
        "status #{status}."
    )
  end

  # The server unreachable, or a 200 whose connection closed before the
  # first byte of its body: Req hands over nothing before the body, so the
  # two cannot be told apart here, and the cause says which.
  defp log_end({:shutdown, {:failed, exception}}, %{connected?: false} = state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} failed before the stream began " <>
        "(#{Exception.message(exception)})."
    )
  end

  defp log_end({:shutdown, {:failed, exception}}, %{connected?: true} = state) do
    Logger.warning(
      "The domain event stream at #{state.base_url} broke while streaming: " <>
        "#{Exception.message(exception)}"
    )
  end

  defp log_end({:shutdown, {:crashed, crash}}, state),
    do: Logger.error("The domain event stream request to #{state.base_url} crashed: " <> crash)

  # The stall watchdog killed it, and logged why.
  defp log_end(:killed, _state), do: :ok

  # The connection process catches what its request raises, so only an
  # exit signal from another process, such as one sent from a remote
  # console, ends it with any other reason. The reason can hold anything,
  # so only its shape is logged.
  defp log_end(reason, state) do
    shape = Crash.format_without_arguments(:exit, reason, [])

    Logger.error(
      "The domain event stream request to #{state.base_url} crashed: " <>
        String.trim_trailing(shape)
    )
  end

  defp resume_point(nil = _position), do: "reading from the start of the outbox"
  defp resume_point(position), do: "resuming after position #{position}"

  # The first chunk of a 200's body: the connection works.
  defp note_connected(%{connected?: true} = state), do: state

  defp note_connected(state) do
    Logger.info(
      "Connected to the domain event stream at #{state.base_url}, #{resume_point(state.position)}."
    )

    %{state | connected?: true}
  end

  # What the checkpoint's calls need to reach the server.
  # The connection the stream's calls to the server take, with the time
  # they may take when the stream was given one.
  defp connection(%{server_call_timeout: nil} = state),
    do: [base_url: state.base_url, api_token: state.api_token]

  defp connection(state),
    do: [base_url: state.base_url, api_token: state.api_token, timeout: state.server_call_timeout]

  # Req retries nothing on its own: this process owns reconnecting. No
  # receive timeout either, since the stream stays open for as long as the
  # server runs: the stall watchdog notices a dead connection instead. The
  # body streams through `forward/3`, in the connection process, so the
  # socket is read only as fast as `owner` handles it.
  defp request(state, owner) do
    Req.new(
      base_url: state.base_url,
      url: @stream_path,
      auth: {:bearer, state.api_token},
      headers: [{"accept", "text/event-stream"} | last_event_id(state.position)],
      into: fn {:data, chunk}, acc -> forward(chunk, acc, owner) end,
      retry: false,
      receive_timeout: :infinity
    )
  end

  defp last_event_id(nil = _position), do: []
  defp last_event_id(position), do: [{"last-event-id", position}]

  # The connection process: it sends the request, and `forward/3` hands
  # the stream process each chunk of a 200's body. It returns, and so ends
  # normally, once the server ended the stream, and otherwise ends with
  # `{:shutdown, cause}`, which the stream process logs, so a connection
  # that ends as connections do writes no crash report. A 200 that is not
  # `text/event-stream` fails the connection, as the SSE spec has it.
  defp read(request) do
    case get(request) do
      {:ok, %Req.Response{status: 200} = response} ->
        if not event_stream?(response),
          do: exit({:shutdown, {:content_type, content_type(response)}})

      {:ok, %Req.Response{status: status}} ->
        exit({:shutdown, {:status, status}})

      {:error, exception} ->
        exit({:shutdown, {:failed, exception}})

      {:crashed, crash} ->
        exit({:shutdown, {:crashed, crash}})
    end
  end

  # Req raises on some requests it cannot make, such as a URL without
  # http:// or https://. The crash is caught here, so that the stream logs
  # it once, formatted without the arguments of its stack frames: they hold
  # the request's headers, the API token included, and the runtime's own
  # report of a crashed process would print them.
  defp get(request) do
    Req.get(request)
  catch
    kind, reason -> {:crashed, format_crash(kind, reason, __STACKTRACE__)}
  end

  # A base URL whose scheme is not http or https. Finch's message names the
  # scheme and the URL, which every line of the stream names already, so it
  # holds no secret, and it tells the Janus admin what to fix.
  defp format_crash(:error, %ArgumentError{} = error, [{Finch.Request, :parse_url, _, _} | _]) do
    Exception.message(error) <>
      "; check that SERVER_BASE_URL starts with http:// or https://."
  end

  # Finch's connection pool exits with the error a request raised in it and
  # that error's stack, as on a port out of range: it is told as the error
  # it is, where it happened.
  defp format_crash(
         :exit,
         {error, [{_module, _function, _arity, _location} | _] = stack},
         _stack
       ),
       do: Crash.format_without_arguments(:error, error, stack)

  defp format_crash(kind, reason, stack), do: Crash.format_without_arguments(kind, reason, stack)

  # The media type decides, whatever its parameters and letter case.
  defp event_stream?(response) do
    case content_type(response) do
      nil -> false
      content_type -> media_type(content_type) == "text/event-stream"
    end
  end

  defp content_type(response) do
    case Req.Response.get_header(response, "content-type") do
      [content_type | _rest] -> content_type
      [] -> nil
    end
  end

  defp media_type(content_type) do
    [media_type | _parameters] = String.split(content_type, ";", parts: 2)
    media_type |> String.trim() |> String.downcase()
  end

  # Runs in the connection process for each chunk of the body. A chunk of a
  # 200 goes to the stream process, and the next is read only once it is
  # acknowledged: the socket is passive, so until then the server's writes
  # wait in TCP's buffers and flow control, not in the stream's mailbox.
  # The wait needs no timeout: the stream process is linked, so the
  # connection dies with it, and the acknowledgement's reference is new for
  # each chunk, so no other one can be taken for it. The body of another
  # status, or of a 200 that is not `text/event-stream`, is not read at all.
  defp forward(chunk, {_request, response} = acc, owner) do
    if response.status == 200 and event_stream?(response) do
      ack = make_ref()
      send(owner, {:data, self(), ack, chunk})
      receive do: ({:ack, ^ack} -> {:cont, acc})
    else
      {:halt, acc}
    end
  end
end
