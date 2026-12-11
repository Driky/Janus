defmodule ServerWeb.DomainEventStream do
  @moduledoc """
  Serves the outbox as server-sent events, on a connection held open until
  the client goes.

  Each domain event goes out as one stream message: its `id` is the
  domain event's position in the outbox (`Server.DomainEvents.Position`),
  written as one opaque token by `ServerWeb.StreamPosition`, its `data`
  the `DomainEvent` envelope as JSON (`ServerWeb.Schemas.DomainEvent`),
  which names the Event a domain event is about and its Event version, and
  it has no `event` field, so an SSE client sees the default `message`
  type and tells domain events apart by the envelope's `type`. The
  exceptions are a replay of a parked stream message (see "Replays"), and
  the messages about a frozen Event (see "Frozen Events").
  Stream messages go out in the outbox's reading order,
  `(transaction_id, sequence)`, each once per connection. Across
  transactions that is the order in which they took their IDs, not the
  order in which they committed, so a domain event can go out before a
  domain event that caused it; the domain events of one transaction keep
  their order (see `Server.DomainEvents.Feed`). The order in which an
  Event changed is the order of its Event versions, which a client reads
  from the envelope, and the stream sends an early domain event as held so
  the server hands it on in that order (see "Frozen Events").
  The stream starts with a `retry` field, the time a generic SSE client
  waits before it reconnects.

  ## Reading the outbox

  The stream reads the domain events past the last position it sent (or
  passed over), a batch at a time until a batch comes back short, so a large
  backlog is never loaded whole and no database connection is held between
  reads. It reads when it starts, whenever `Server.DomainEvents.Feed` wakes
  it after a command committed, and every poll interval with no wake-up: a
  wake-up is best effort, and the poll is what makes the stream durable and
  covers anything else. A wake-up reaches only the nodes connected to the
  one that committed, and after a restart of the PubSub (its registry loses
  the subscriptions) an open stream stays unsubscribed and relies on the
  poll alone until its client reconnects. It subscribes before its first
  read, so a domain event committed in between still wakes it, and handles
  all the wake-ups queued at once with one read.

  `Server.DomainEvents.Feed.list_after/2` only reads rows past the
  visibility horizon, so a row waits while any older transaction that wrote
  anything is still open, anywhere on the Postgres cluster: any write
  transaction that overlaps a commit, however short. The horizon adds
  latency, never loss: a wake-up from a commit can find nothing new, and
  nothing wakes the stream when the older transaction ends unless it
  recorded domain events. So while a read finds rows held back, the stream
  reads again soon, after `:held_back_retry`, then twice as long each time
  it is still held back, up to the poll interval; once a read finds nothing
  held back, it waits for the poll interval again. A read that fails because
  the database is away waits for the poll interval too.

  ## Held back by the horizon

  A transaction left open anywhere on the cluster (a session idle in a
  transaction, a prepared transaction never committed nor rolled back, a
  long `CREATE INDEX CONCURRENTLY`, another application's database on the
  same Postgres) holds the stream back for as long as it stays open, while
  the keep-alives make the stream look healthy. Each read also says
  whether committed rows past the stream's position wait behind the
  horizon (`t:Server.DomainEvents.Feed.horizon/0`), in the same
  statement, so watching for it costs no query. A stall is one
  transaction holding the stream back: when a read finds a younger
  horizon, that transaction has ended and a new stall starts, with its
  own clock, so steady load, where each read is held back by a different
  short transaction, does not warn, and a real stall after a warned one
  warns again. When the last read of a catch-up has been held back by
  one transaction for `:held_back_warning_after`, the stream logs one
  warning per stall, naming its position, the horizon's transaction ID
  and how long it has been held, and emits the
  `[:server, :domain_events, :stream, :held_back]` telemetry event, with
  the `duration` in milliseconds and the `position` and `xmin` as
  metadata. Once that transaction has ended (a read finds nothing held
  back any more, or a younger horizon), it logs at info how long the
  stall lasted. Setting `idle_in_transaction_session_timeout` on the
  database's roles ends sessions left idle in a transaction; a prepared
  transaction must be ended by hand (`COMMIT PREPARED` or
  `ROLLBACK PREPARED`, see `pg_prepared_xacts`).

  A read that fails because the database is away for a moment (see
  `Server.DomainEvents.Feed.retryable?/1`) logs a warning and leaves the
  stream open: keep-alives go on, and the next poll reads again from the
  same position. A read that fails for any other reason (a missing table, a
  missing grant) raises, which ends the stream with the error in the log,
  rather than keep a stream open that looks healthy and sends nothing. A
  client that resumes past the outbox's last position is still served,
  and a warning names both positions. The outbox's retention
  (`Server.DomainEvents.Retention`) always keeps the last row, so a
  position the stream handed out never lands past the end because rows
  were deleted, and a client that sends no `Last-Event-ID` starts at the
  first row retained. (A position of another database is refused before
  the stream starts, by `ServerWeb.DomainEventStreamController`.)

  An outbox row whose type has no `DomainEvent` variant is a domain event
  no client could decode: it is never sent, a warning names its type,
  envelope ID and position (never its payload), and the stream moves past
  it. When the last rows of a batch were skipped, the stream then sends a
  stream message with only an `id`, the position of the last of them: it
  moves the client's Last-Event-ID past them and dispatches nothing, so a
  reconnect does not read them again.

  ## Replays

  A stream served for a consumer (`:consumer`, the requesting API client)
  sends the replays a Janus admin asked for that consumer
  (`Server.DomainEvents.ParkedStreamMessages.replay/4`): on every read, at
  its start, on a wake-up and at each poll, and before each batch, it
  claims them in one statement that marks them sent
  (`ParkedStreamMessages.claim_replays/2`), so two streams of one consumer
  never both send one, and sends each as `event: replay`, with no `id`, so
  no client's position moves, and data
  `{"position": ..., "replay": <its number>, "domain_event": <envelope>}`
  (`ServerWeb.Schemas.ParkedStreamMessageReplay`), the number the consumer
  echoes with the outcome. A claim that fails
  because the database is away is logged as a read is, and tried again at
  the next read. Once the client has gone, the replays claimed and not
  written yet go back unsent (`ParkedStreamMessages.give_back_replays/3`),
  so the consumer's next stream sends them. A claimed replay of a row
  with no `DomainEvent` variant, which `replay/4` refuses, so one asked
  for before it did, stays off the wire as such a row always does: its
  record opens again with why
  (`ParkedStreamMessages.reopen_unsendable_replay/3`). Giving back or
  opening again writes once the claim has committed: should the database
  be away then, the stream does not crash, but warns that those replays
  stay claimed, which no stream sends again, for a Janus admin to ask for
  them again; any other error raises, as a read's does.

  ## Frozen Events

  A stream served for a consumer reads, once per batch, after the batch,
  the Events frozen for it (`Server.DomainEvents.FrozenEvents`), and sends
  a domain event about one of them as `event: held`, with its `id` and its
  envelope as data, so that a consumer that does not know the Event is
  frozen (it restarted, or it overlaps the one that froze it during a
  deploy) holds it back rather than handle it. It sends an early domain
  event the same way: one read before a domain event of its Event with a
  lower Event version, which comes later in the outbox's order (the read
  of the batch says it, `Server.DomainEvents.StoredEvent`'s `early`), so
  the consumer holds it back, the server freezes the Event for order, and
  replays its held stream messages in the order of their versions once
  the consumer has reached the lower ones. A consumer that does not know
  `event: held` skips it and keeps its position, so it would never handle
  an early domain event: every consumer must know it. A stream served for
  no consumer sends nothing as held. The order and the horizon of the
  feed are untouched.

  Before each batch, as for replays, the stream claims in one statement
  the resume notices of its consumer, one per frozen Event that resumed
  (`FrozenEvents.claim_resumes/2`), and sends each as `event: resumed`,
  with no `id` and data `{"event_id": ...}`
  (`ServerWeb.Schemas.FrozenEventResumeNotice`), so the consumer redraws
  the Event. Once the client has gone, those claimed and not written go
  back unsent (`FrozenEvents.give_back_resumes/3`); should the database be
  away then, the stream warns that they stay claimed.

  ## Keep-alive and the end of the stream

  When nothing was sent for the keep-alive interval, the stream sends the
  comment `: keep-alive`, which SSE clients ignore. It keeps proxies with
  an idle timeout from closing a quiet stream, and it is the write that
  finds out a client has gone: the stream only learns it from a write that
  fails. It then ends normally, logging one line at info.

  When the server shuts down (a deploy), the stream ends its response at
  once, rather than hold the shutdown for Thousand Island's
  `shutdown_timeout`, and the client reconnects with its Last-Event-ID. It
  ends the same way when its connection's supervisor exits for any other
  reason, and ignores the exits of the other processes linked to it.

  ## Options

    * `:batch_size`: the most domain events read at once, 100 by default.
    * `:poll_interval`: how long the stream waits for a wake-up before it
      reads anyway, in milliseconds, 5000 by default.
    * `:keep_alive_interval`: how long the stream may stay quiet before it
      sends a keep-alive, in milliseconds, 15000 by default. It counts from
      the last write, however often the stream is woken in between.
    * `:retry`: the `retry` field, in milliseconds, 3000 by default.
    * `:held_back_warning_after`: how long the visibility horizon may hold
      the stream back before it warns, in milliseconds, 30000 by default
      (see "Held back by the horizon").
    * `:held_back_retry`: how long the stream waits before it reads again
      after a read held back by the horizon, in milliseconds, 50 by
      default; it doubles while the stream stays held back, up to the
      poll interval (see "Reading the outbox").
    * `:pubsub`: the `Phoenix.PubSub` to be woken on, as in
      `Server.DomainEvents.Feed.subscribe/1`.
    * `:consumer`: the consumer whose replays the stream sends, the
      requesting API client's name; none, and it sends no replay.
  """

  require Logger

  alias Server.DomainEvents.{
    ClaimedReplay,
    Feed,
    FrozenEvents,
    ParkedStreamMessages,
    Position,
    StoredEvent
  }

  alias ServerWeb.Schemas.DomainEvent
  alias ServerWeb.StreamPosition

  @default_batch_size 100
  @default_poll_interval 5_000
  @default_keep_alive_interval 15_000
  @default_retry 3_000
  @default_held_back_warning_after 30_000
  @default_held_back_retry 50

  @held_back_event [:server, :domain_events, :stream, :held_back]

  @keep_alive ": keep-alive\n\n"

  @typep state :: %{
           conn: Plug.Conn.t(),
           parent: pid() | :undefined,
           consumer: String.t() | nil,
           wire_types: MapSet.t(String.t()),
           after_position: Position.t(),
           client_position: Position.t(),
           batch_size: pos_integer(),
           poll_interval: pos_integer(),
           keep_alive_interval: pos_integer(),
           held_back_warning_after: non_neg_integer(),
           held_back_retry: pos_integer(),
           retry_after: pos_integer() | nil,
           next_poll_at: integer(),
           last_sent_at: integer(),
           held_back: held_back()
         }

  # Whether the visibility horizon holds the stream back: since when, by
  # which transaction (the horizon), and whether it warned about it yet,
  # once per stall.
  @typep held_back ::
           :no | {:since, integer(), xmin :: non_neg_integer(), warned? :: boolean()}

  # Every step returns the new state, or {:closed, conn} once a write
  # failed, which ends the stream.
  @typep step :: {:ok, state()} | {:closed, Plug.Conn.t()}

  @doc """
  Streams the domain events past `after_position` on `conn`, and returns the
  conn once the client has gone.
  """
  @spec serve(Plug.Conn.t(), Position.t(), keyword()) :: Plug.Conn.t()
  def serve(conn, %Position{} = after_position, opts \\ []) do
    retry = Keyword.get(opts, :retry, @default_retry)

    # Before the first read, so a domain event committed between that read
    # and the subscription still wakes the stream.
    :ok = Feed.subscribe(Keyword.take(opts, [:pubsub]))

    conn =
      conn
      |> Plug.Conn.put_resp_content_type("text/event-stream", nil)
      # no-transform also keeps Bandit from compressing the stream, which
      # would hold messages back until a compressed block fills.
      |> Plug.Conn.put_resp_header("cache-control", "no-cache, no-transform")
      # Asks a buffering proxy (nginx, and the proxies that honour it) to
      # pass each chunk on at once.
      |> Plug.Conn.put_resp_header("x-accel-buffering", "no")
      |> Plug.Conn.send_chunked(200)

    now = now()

    state = %{
      conn: conn,
      parent: parent(),
      consumer: Keyword.get(opts, :consumer),
      # Once per stream, not once per stream message sent.
      wire_types: MapSet.new(DomainEvent.types()),
      after_position: after_position,
      client_position: after_position,
      batch_size: Keyword.get(opts, :batch_size, @default_batch_size),
      poll_interval: Keyword.get(opts, :poll_interval, @default_poll_interval),
      keep_alive_interval: Keyword.get(opts, :keep_alive_interval, @default_keep_alive_interval),
      held_back_warning_after:
        Keyword.get(opts, :held_back_warning_after, @default_held_back_warning_after),
      held_back_retry: Keyword.get(opts, :held_back_retry, @default_held_back_retry),
      retry_after: nil,
      next_poll_at: now,
      last_sent_at: now,
      held_back: :no
    }

    :ok = warn_if_past_end(state)

    result =
      with {:ok, state} <- write(state, ["retry: ", Integer.to_string(retry), "\n\n"]),
           {:ok, state} <- read(state),
           do: loop(state)

    {:closed, conn} = result
    conn
  end

  # Reads on every wake-up and when the poll is due, and sends a keep-alive
  # when nothing was sent for the keep-alive interval, until a write fails.
  # The keep-alive depends only on the time since the last write: wake-ups
  # whose reads send nothing (a row with no DomainEvent variant) do not
  # hold it back, however often they come.
  @spec loop(state()) :: {:closed, Plug.Conn.t()}
  defp loop(state) do
    receive do
      {Feed, :appended} ->
        :ok = drain_wake_ups()

        with {:ok, state} <- read(state),
             {:ok, state} <- keep_alive_if_due(state),
             do: loop(state)

      {:EXIT, parent, _reason} = exit when parent == state.parent ->
        end_for_parent_exit(state, exit)

      # Another linked process (the socket's port, a PubSub registry
      # partition) says nothing about the server: dropped, so these never
      # pile up for the life of the connection.
      {:EXIT, _linked, _reason} ->
        loop(state)
    after
      wait(state) ->
        with {:ok, state} <- poll_if_due(state),
             {:ok, state} <- keep_alive_if_due(state),
             do: loop(state)
    end
  end

  # Bandit runs an HTTP/1.1 request in Thousand Island's connection process,
  # which traps exits, so a server shutting down (a deploy) reaches the
  # stream as an exit from its parent, and would otherwise wait out Thousand
  # Island's shutdown_timeout before killing the stream. A parent that
  # crashed or was killed reaches it the same way, with another reason, and
  # the stream would otherwise run on with no supervisor. Either way the
  # stream ends its response and puts the message back, so the connection
  # process, once the request has returned, stops as its parent's exit
  # asks. The client reconnects with its Last-Event-ID, to whichever server
  # serves it next.
  defp end_for_parent_exit(state, {:EXIT, _parent, reason} = exit) do
    Logger.info(
      "domain event stream ended after position #{event_id(state.after_position)}: " <>
        "the connection's supervisor exited (#{inspect(reason)}), as when the server shuts down"
    )

    send(self(), exit)
    {:closed, state.conn}
  end

  # The process that started the one running the request: under Bandit,
  # Thousand Island's connection supervisor, the one whose exit stops it.
  defp parent do
    {:parent, parent} = Process.info(self(), :parent)
    parent
  end

  # One read sends everything committed so far, so the wake-ups queued
  # behind the one being handled have nothing left to announce.
  defp drain_wake_ups do
    receive do
      {Feed, :appended} -> drain_wake_ups()
    after
      0 -> :ok
    end
  end

  # Until the first of the next poll and the next keep-alive.
  defp wait(state) do
    keep_alive_at = state.last_sent_at + state.keep_alive_interval
    max(min(state.next_poll_at, keep_alive_at) - now(), 0)
  end

  @spec poll_if_due(state()) :: step()
  defp poll_if_due(state) do
    if now() >= state.next_poll_at, do: read(state), else: {:ok, state}
  end

  @spec keep_alive_if_due(state()) :: step()
  defp keep_alive_if_due(state) do
    if now() >= state.last_sent_at + state.keep_alive_interval,
      do: write(state, @keep_alive),
      else: {:ok, state}
  end

  # Sends every domain event after the last one read, and schedules the
  # next poll:
  # soon while the last read was held back by the horizon, the poll
  # interval otherwise.
  @spec read(state()) :: step()
  defp read(state) do
    with {:ok, state} <- catch_up(state),
         do: {:ok, %{state | next_poll_at: now() + (state.retry_after || state.poll_interval)}}
  end

  # A batch at a time, until a batch comes back short or a read fails. The
  # replays asked for the consumer go out before each batch, so a long
  # catch-up does not hold them back.
  @spec catch_up(state()) :: step()
  defp catch_up(state) do
    with {:ok, state} <- send_resumes(state),
         {:ok, state} <- send_replays(state),
         do: catch_up_batch(state)
  end

  defp catch_up_batch(state) do
    case list_after(state) do
      {:ok, {events, horizon, frozen}} -> send_batch(state, events, horizon, frozen)
      # The database is away: reading again soon would only fail again.
      :error -> {:ok, %{state | retry_after: nil}}
    end
  end

  defp send_batch(state, events, horizon, frozen) do
    sent =
      Enum.reduce_while(events, {:ok, state}, fn event, {:ok, state} ->
        case send_event(state, event, frozen) do
          {:ok, state} -> {:cont, {:ok, %{state | after_position: Position.of(event)}}}
          {:closed, conn} -> {:halt, {:closed, conn}}
        end
      end)

    with {:ok, state} <- send_position(sent) do
      if length(events) == state.batch_size,
        do: catch_up(state),
        else: {:ok, state |> note_horizon(horizon) |> retry_if_held_back(horizon)}
    end
  end

  # Held back rows wait for an older transaction to end, and nothing wakes
  # the stream when it does unless it recorded a domain event: most such
  # transactions are short, so the stream reads again soon, after a delay
  # that doubles up to the poll interval while it stays held back.
  @spec retry_if_held_back(state(), Feed.horizon()) :: state()
  defp retry_if_held_back(state, :clear), do: %{state | retry_after: nil}

  defp retry_if_held_back(%{retry_after: nil} = state, {:held_back, _xmin}),
    do: %{state | retry_after: min(state.held_back_retry, state.poll_interval)}

  defp retry_if_held_back(state, {:held_back, _xmin}),
    do: %{state | retry_after: min(state.retry_after * 2, state.poll_interval)}

  # A stream held back by the horizon looks healthy (its keep-alives go
  # on) while it sends nothing: an open transaction anywhere on the
  # Postgres cluster, such as a session idle in a transaction or a
  # prepared transaction left open, holds it back until it ends. Past the
  # threshold the stream says so, once per stall. Only the last read of a
  # catch-up counts: a full batch is followed by another read anyway.
  @spec note_horizon(state(), Feed.horizon()) :: state()
  defp note_horizon(%{held_back: :no} = state, :clear), do: state

  defp note_horizon(%{held_back: {:since, _since, _xmin, false}} = state, :clear),
    do: %{state | held_back: :no}

  defp note_horizon(%{held_back: {:since, _since, _xmin, true} = stall} = state, :clear) do
    :ok = log_stall_ended(state, stall)
    %{state | held_back: :no}
  end

  defp note_horizon(%{held_back: :no} = state, {:held_back, xmin} = horizon),
    do: note_horizon(%{state | held_back: {:since, now(), xmin, false}}, horizon)

  # The transaction that held the stream back has ended, and a younger
  # one holds it back now: a new stall, with a clock of its own.
  defp note_horizon(
         %{held_back: {:since, _since, stalled_xmin, warned?} = stall} = state,
         {:held_back, xmin}
       )
       when xmin > stalled_xmin do
    if warned?, do: log_stall_ended(state, stall)
    note_horizon(%{state | held_back: :no}, {:held_back, xmin})
  end

  defp note_horizon(
         %{held_back: {:since, _since, _stalled_xmin, true}} = state,
         {:held_back, _xmin}
       ),
       do: state

  defp note_horizon(%{held_back: {:since, since, _xmin, false}} = state, {:held_back, xmin}) do
    held_for = now() - since

    if held_for >= state.held_back_warning_after do
      warn_held_back(state, xmin, held_for)
      %{state | held_back: {:since, since, xmin, true}}
    else
      state
    end
  end

  # Only a stall the stream warned about: the log then shows how long it
  # lasted in all.
  defp log_stall_ended(state, {:since, since, xmin, true}) do
    Logger.info(
      "domain event stream is no longer held back by the visibility horizon, after " <>
        "#{now() - since} ms, at position #{event_id(state.after_position)}: " <>
        "transaction #{xmin}, which held it back, has ended"
    )
  end

  defp warn_held_back(state, xmin, held_for) do
    position = event_id(state.after_position)

    Logger.warning(
      "domain event stream after position #{position} has been held back for #{held_for} ms " <>
        "by the visibility horizon, transaction #{xmin}: committed domain events past it wait " <>
        "for that transaction, the oldest still open on the Postgres cluster, to end (a session " <>
        "idle in a transaction or a prepared transaction left open holds it until it ends)"
    )

    :telemetry.execute(@held_back_event, %{duration: held_for}, %{position: position, xmin: xmin})
  end

  # After a batch whose last domain events were skipped, the client's
  # Last-Event-ID would stay behind them, and each reconnect would read
  # them again: a message with an id and no data moves it past them without
  # dispatching a domain event.
  @spec send_position(step()) :: step()
  defp send_position({:ok, state} = step) do
    if Position.compare(state.after_position, state.client_position) == :gt do
      with {:ok, state} <- write(state, ["id: ", event_id(state.after_position), "\n\n"]),
           do: {:ok, %{state | client_position: state.after_position}}
    else
      step
    end
  end

  defp send_position(step), do: step

  # The batch, and the Events frozen for the stream's consumer, read once
  # per batch, after it: a freeze committed before the batch was read is
  # seen, and one committed since is the consumer's own to know.
  defp list_after(state) do
    read_outbox(state, fn ->
      {events, horizon} = Feed.list_after(state.after_position, state.batch_size)
      {events, horizon, frozen_events(state.consumer, events)}
    end)
  end

  defp frozen_events(nil = _consumer, _events), do: MapSet.new()
  defp frozen_events(_consumer, []), do: MapSet.new()
  defp frozen_events(consumer, _events), do: FrozenEvents.frozen_event_ids(consumer)

  # A client resuming past the outbox's last row hears nothing until the
  # outbox passes its position. It is still served, but the log says why
  # it is quiet. Without a Last-Event-ID, the stream starts at the start,
  # never past the end.
  defp warn_if_past_end(state) do
    with false <- state.after_position == Position.start(),
         {:ok, last_position} <- read_outbox(state, &Feed.last_position/0),
         :gt <- Position.compare(state.after_position, last_position) do
      Logger.warning(
        "domain event stream resumes after position #{event_id(state.after_position)}, " <>
          "past the outbox's last position #{event_id(last_position)}: it sends nothing " <>
          "until the outbox passes it"
      )
    else
      _not_past_end -> :ok
    end
  end

  # The database can be away for a moment (Postgres restarting, a pool
  # checkout timing out). The stream stays open, its keep-alives go on, and
  # the next poll reads again from the same position, so the client sees a
  # healthy connection and nothing is lost. Any other error (the outbox
  # renamed by a migration, a missing grant) would fail every read the same
  # way, while keep-alives made the stream look healthy: it raises, which
  # ends the stream where the log shows it, and the client reconnects.
  defp read_outbox(state, read) do
    {:ok, read.()}
  rescue
    error ->
      if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)

      Logger.warning(
        "domain event stream could not read the outbox after position " <>
          "#{event_id(state.after_position)}, it reads again at the next poll: " <>
          Exception.message(error)
      )

      :error
  end

  # A row whose type has no DomainEvent variant is passed over, its payload
  # kept out of the log.
  @spec send_event(state(), StoredEvent.t(), MapSet.t(Ecto.UUID.t())) :: step()
  defp send_event(state, %StoredEvent{} = event, frozen) do
    if MapSet.member?(state.wire_types, event.type) do
      with {:ok, state} <- write(state, message(state, event, frozen)),
           do: {:ok, %{state | client_position: Position.of(event)}}
    else
      Logger.warning(
        "skipped domain event #{event.event_id} at position #{event_id(Position.of(event))}: " <>
          "its type #{event.type} has no DomainEvent variant"
      )

      {:ok, state}
    end
  end

  # A domain event about an Event frozen for the consumer, or an early one,
  # goes out as event: held, so the consumer holds it back rather than
  # handle it. A stream for no consumer holds nothing back: it has no
  # frozen Events and no checkpoint to hold at.
  defp message(state, %StoredEvent{} = event, frozen) do
    [
      kind(state, event, frozen),
      "id: ",
      event_id(Position.of(event)),
      "\ndata: ",
      JSON.encode!(envelope(event)),
      "\n\n"
    ]
  end

  defp kind(%{consumer: nil}, _event, _frozen), do: []

  defp kind(_state, event, frozen) do
    if MapSet.member?(frozen, StoredEvent.about_event(event.payload)) or event.early,
      do: "event: held\n",
      else: []
  end

  # A domain event about an Event names it at envelope level too, with its
  # Event version, so a consumer groups the stream messages of one Event
  # and tells their order without reading their payloads; one about no
  # Event has neither, as its variant. The one place the envelope is
  # built, for the stream and for a replay.
  defp envelope(%StoredEvent{} = event) do
    envelope = %{
      type: event.type,
      id: event.event_id,
      occurred_at: DateTime.to_iso8601(event.occurred_at),
      data: event.payload
    }

    case StoredEvent.about_event(event.payload) do
      nil -> envelope
      event_id -> Map.merge(envelope, %{event_id: event_id, event_version: event.event_version})
    end
  end

  # The resume notices of the stream's consumer, each claimed in one
  # statement so that two streams of one consumer never both send it, and
  # sent with no id: it moves no position. Once the client has gone, the
  # ones not written are given back, as replays are.
  @spec send_resumes(state()) :: step()
  defp send_resumes(%{consumer: nil} = state), do: {:ok, state}

  defp send_resumes(state) do
    claimed_at = DateTime.utc_now()
    claim = fn -> FrozenEvents.claim_resumes(state.consumer, claimed_at) end

    case read_outbox(state, claim) do
      {:ok, resumes} -> write_resumes(state, resumes, claimed_at)
      :error -> {:ok, state}
    end
  end

  defp write_resumes(state, [], _claimed_at), do: {:ok, state}

  defp write_resumes(state, [{_id, event_id} | rest] = unsent, claimed_at) do
    data = JSON.encode!(%{event_id: event_id})

    case write(state, ["event: resumed\ndata: ", data, "\n\n"]) do
      {:ok, state} ->
        write_resumes(state, rest, claimed_at)

      {:closed, conn} ->
        give_back = fn -> FrozenEvents.give_back_resumes(state.consumer, unsent, claimed_at) end
        :ok = settle_resumes(state, unsent, give_back)
        {:closed, conn}
    end
  end

  # As settle_claims/4 for replays: a database away as the stream gives
  # them back leaves them claimed, which the warning says.
  defp settle_resumes(state, resumes, give_back) do
    give_back.()
  rescue
    error ->
      if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)
      events = Enum.map_join(resumes, ", ", fn {_id, event_id} -> event_id end)

      Logger.warning(
        "domain event stream could not give back the resume notices of Events #{events} of " <>
          "consumer #{state.consumer}, so they may stay claimed and no stream sends them " <>
          "again: the consumer redraws those Events at their next domain event. " <>
          Exception.message(error)
      )
  end

  # The replays a Janus admin asked for the stream's consumer, each claimed
  # in one statement so that two streams of one consumer (the old and the
  # new bot of a deploy) never both send it. A replay goes out with no id,
  # so no client's position moves: it is out of the stream's order.
  @spec send_replays(state()) :: step()
  defp send_replays(%{consumer: nil} = state), do: {:ok, state}

  defp send_replays(state) do
    claimed_at = DateTime.utc_now()
    claim = fn -> ParkedStreamMessages.claim_replays(state.consumer, claimed_at) end

    case read_outbox(state, claim) do
      {:ok, replays} -> write_replays(state, replays, claimed_at)
      :error -> {:ok, state}
    end
  end

  # A replay is claimed before it is written: once the client has gone, the
  # ones not written are given back, so the consumer's next stream sends
  # them rather than leave them claimed and never sent.
  defp write_replays(state, [], _claimed_at), do: {:ok, state}

  # A row the stream never sends (replay/4 refuses it, so a replay asked for
  # before it did) stays off the wire, as send_event keeps it.
  defp write_replays(state, [replay | _rest] = unsent, claimed_at) do
    if MapSet.member?(state.wire_types, replay.event.type),
      do: write_replay(state, unsent, claimed_at),
      else: skip_replay(state, unsent, claimed_at)
  end

  defp skip_replay(state, [replay | rest], claimed_at) do
    reopen = fn ->
      ParkedStreamMessages.reopen_unsendable_replay(state.consumer, replay, claimed_at)
    end

    :ok = settle_claims(state, "open again", [replay], reopen)
    write_replays(state, rest, claimed_at)
  end

  defp write_replay(state, [replay | rest] = unsent, claimed_at) do
    case write(state, replay_message(replay)) do
      {:ok, state} ->
        write_replays(state, rest, claimed_at)

      {:closed, conn} ->
        give_back = fn ->
          ParkedStreamMessages.give_back_replays(state.consumer, unsent, claimed_at)
        end

        :ok = settle_claims(state, "give back", unsent, give_back)
        {:closed, conn}
    end
  end

  # Settling a claim (giving it back, opening it again) writes once the
  # claim has committed. A database away at that moment (Postgres
  # restarting, a pool checkout timing out) must not end the stream with a
  # crash that leaves the claims behind with nothing said: the replays stay
  # claimed, which no stream sends again, so the warning names them for a
  # Janus admin to ask for again. Any other error raises, as a read does.
  defp settle_claims(state, action, replays, settle) do
    settle.()
  rescue
    error ->
      if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)
      tokens = Enum.map_join(replays, ", ", &event_id(Position.of(&1.event)))

      Logger.warning(
        "domain event stream could not #{action} the replays at positions #{tokens} of " <>
          "consumer #{state.consumer}, so they may stay claimed and no stream sends them " <>
          "again: a Janus admin can ask for them again. " <> Exception.message(error)
      )
  end

  defp replay_message(%ClaimedReplay{event: event, replay: replay}) do
    data = %{
      position: event_id(Position.of(event)),
      replay: replay,
      domain_event: envelope(event)
    }

    ["event: replay\ndata: ", JSON.encode!(data), "\n\n"]
  end

  defp event_id(position), do: StreamPosition.event_id(position)

  # A write that fails means the client has gone (it closed the connection,
  # or a proxy did). That is routine, so it is logged at info only.
  @spec write(state(), iodata()) :: step()
  defp write(state, data) do
    case Plug.Conn.chunk(state.conn, data) do
      {:ok, conn} ->
        {:ok, %{state | conn: conn, last_sent_at: now()}}

      {:error, reason} ->
        Logger.info(
          "domain event stream ended after position #{event_id(state.after_position)}: " <>
            "the client has gone (#{inspect(reason)})"
        )

        {:closed, state.conn}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
