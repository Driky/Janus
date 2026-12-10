defmodule Bot.Discord.Infrastructure.StatusCardEdits do
  @moduledoc """
  The status card edits: they batch the redraws of status cards, so busy
  events stay within Discord's rate limits (see the rate-limit spike,
  `docs/spikes/status-card-edit-rate.md`). One process for the whole bot,
  keeping each card by its event's ID.

  A change to an event only marks its card as changed (`mark/2`), and the
  caller goes on at once. A card with no redraw started in the last
  `:window` is redrawn at once; otherwise its redraw is due one window
  after the previous one started: the first change after a quiet spell
  shows at once, and a card that keeps changing is redrawn once a window
  at most, never held back until the changes stop, as a debounce would. A
  redraw updates the event's status card from the event as the server
  gives it when it runs
  (`Bot.Discord.Infrastructure.EventPosts.update_status_card/1`), so every
  change marked before it started is in it. It is one Discord request, the
  card's edit, and two more when Discord closed the post for quiet (the
  refused edit has the post reopened, then the card edited again); an
  event with no post recorded has its whole post drawn instead. A change
  to the roster never changes the post's title or tag, and creates no
  post, so a redraw neither retitles nor retags the post nor sweeps the
  forum for duplicates. A card has at most one redraw in flight: a change
  marked meanwhile is picked up by the next, due one window after the one
  in flight started, or at once when it ends if that is later.

  The whole bot starts at most `:requests_per_second` redraws in any second,
  and keeps at most `:max_in_flight` in flight, whichever cards they are
  for. A redraw is one request, the card's edit, so the cap keeps card
  edits within a fifth of Discord's 50 requests per second for the whole
  bot; a closed post adds two requests to its redraw, and an event with no
  post recorded the whole post's drawing. The bound in flight keeps
  redraws that wait on a route Nostrum slows (a route Discord limits, or
  the pause of every request of the bot after a 429) from piling up
  requests in Nostrum's queue, and bounds the drawings of whole posts,
  which read the forum and the guild. The cards waiting for a slot go out
  oldest change first, by the time each was first marked since its last
  redraw started. Every redraw started counts, for its card's window and
  the cap.

  The bound lets through `:max_in_flight` redraws per redraw's duration. A
  redraw of one request takes a fraction of the 0.5 to 1.5 seconds drawing
  the whole post does, roughly 0.1 to 0.5 seconds, neither duration
  measured: 3 in flight let through 30 a second at 0.1 seconds and 6 at
  0.5. So the cap of 10 a second limits the bot while a redraw takes under
  0.3 seconds, and the bound above that. Once the busy cards across the
  bot outnumber what that rate redraws in a window (20 while the cap
  limits, 12 at 0.5 seconds a redraw), each card is redrawn less often
  than every window: about every (busy cards / 10) seconds while the cap
  limits, and every (busy cards / 3) times a redraw's duration while the
  bound does. One guild whose routes Nostrum slows can hold the slots and
  delay every other guild's cards. 3 is a conservative choice, not a
  measured number. The bound counts redraws, not requests: a redraw killed
  for its timeout may leave requests queued in Nostrum, which still go out
  after it.

  A redraw always edits the card: the edits cannot know what it shows
  without reading it through Nostrum, which would share the edits' rate
  limit key, and other writers edit it too (the drawing of the whole post,
  on publishing, and on the setup card's Refresh and Publish while no post
  is recorded; a second bot during a deploy). A card is forgotten once it
  is quiet: no change waiting, no redraw in flight and its window passed.
  So the edits hold only the busy cards.

  Each redraw runs in a task of its own under `:task_supervisor`, unlinked
  from the edits, and is killed when it runs past `:timeout`, the stream's
  handler timeout, which is the deadline `EventPosts` gives the update of
  a status card. A redraw that fails (returns an error, raises, throws,
  exits, is taken down by an exit signal or killed for its timeout) is
  logged as an error saying why and what redraws the card, and emits the
  `:telemetry` event `failure_telemetry_event/0`. A crash is logged
  without its message or the arguments of its stack frames (see
  `Bot.Discord.Infrastructure.Crash`), and never takes the edits down. A
  failed redraw is not retried here: the update of a status card already
  runs once more after a failure that may pass, and retrying a lasting one
  (a permission the bot lacks) would only fail again every window. The
  changes the failed redraw was for stay unshown until the next change to
  the event's roster redraws the card: the organizer's Refresh on the
  setup card draws the post only while none is recorded, so it never
  redraws the card of a recorded post. A change marked while the failed
  redraw was in flight is still redrawn after it.

  The edits hold their marks in memory only. A change marked but not yet
  redrawn when the bot stops (a deploy, a crash) is not redrawn until the
  next change to the event's roster, since the stream's checkpoint has
  moved past the domain event that marked it.
  `Bot.Discord.Infrastructure.StatusCardEditsSupervisor` starts them,
  under this module's name, with the task supervisor of their redraws;
  `Bot.Application` starts it before the domain event stream.
  """

  use GenServer

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.EventPosts
  alias Bot.Discord.Infrastructure.RedrawTally

  require Logger

  @typedoc """
  The options it starts with:

  - `:name`: the name it runs under, none by default.
  - `:task_supervisor`: the `Task.Supervisor` the redraws run under.
  - `:window`: how long after a card's redraw started its next one may
    start, in milliseconds.
  - `:requests_per_second`: the budget, how many Discord requests the
    redraws may make in any second; each redraw is charged one as it
    starts.
  - `:max_in_flight`: how many redraws the bot has in flight at most.
  - `:timeout`: how long a redraw may run, in milliseconds.
  - `:redraw`: redraws the status card of an event;
    `Bot.Discord.Infrastructure.EventPosts.update_status_card/1` by
    default.
  - `:clock`: the time now, in milliseconds, monotonic;
    `System.monotonic_time(:millisecond)` by default.
  - `:send_after`: sends a message to a process after a delay in
    milliseconds; `Process.send_after/3` by default.
  """
  @type option ::
          {:name, GenServer.name()}
          | {:task_supervisor, Supervisor.supervisor()}
          | {:window, pos_integer()}
          | {:requests_per_second, pos_integer()}
          | {:max_in_flight, pos_integer()}
          | {:timeout, pos_integer()}
          | {:redraw, (String.t() -> {:ok | {:error, DrawEventPost.failure()}, RedrawTally.t()})}
          | {:clock, (-> integer())}
          | {:send_after, (pid(), term(), non_neg_integer() -> reference())}

  @failure_telemetry_event [:bot, :status_card, :redraw, :failure]
  @start_telemetry_event [:bot, :status_card, :redraw, :start]

  @doc """
  The `:telemetry` event emitted once per failed redraw, with the
  measurement `count` (1) and the metadata `event_id`.
  """
  @spec failure_telemetry_event() :: [:bot | :status_card | :redraw | :failure, ...]
  def failure_telemetry_event, do: @failure_telemetry_event

  @doc """
  The `:telemetry` event emitted as each redraw starts, with the
  measurement `lag`, how long, in milliseconds, the change first marked
  since the card's last redraw started waited for this one, and the
  metadata `event_id` and `discord_server_id`, nil while the edits do not
  know the event's Discord server.
  """
  @spec start_telemetry_event() :: [:bot | :status_card | :redraw | :start, ...]
  def start_telemetry_event, do: @start_telemetry_event

  @doc "Starts the status card edits with `options`."
  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options) do
    {name, options} = Keyword.pop(options, :name)
    GenServer.start_link(__MODULE__, options, if(name, do: [name: name], else: []))
  end

  @doc """
  Marks the status card of the event `event_id` as changed, for the
  status card edits `server`, those running under this module's name by
  default. When they are not running, as between a crash and their
  restart, the change is logged as a warning, and not redrawn.
  """
  @spec mark(GenServer.server(), String.t()) :: :ok
  def mark(server \\ __MODULE__, event_id) do
    # A cast to a name no process holds is dropped silently. The edits may
    # still stop between this check and the cast, a window too narrow to
    # guard.
    if GenServer.whereis(server) do
      GenServer.cast(server, {:mark, event_id})
    else
      Logger.warning(
        "The status card edits are not running, so the status card of event #{event_id} " <>
          "is not redrawn after this change to its roster: the next change to the event's " <>
          "roster redraws it."
      )
    end
  end

  # Each card: when its last redraw started; when it was first marked
  # since, while a change waits; and the reference of its redraw in
  # flight. Each redraw in flight, by its task's reference: its card's
  # event ID and its task's pid. The requests charged to the budget in the
  # last second, each as the instant it was charged and how many, oldest
  # first. The one wake set, if any: its token and when it is due.
  @impl GenServer
  def init(options) do
    {:ok,
     %{
       task_supervisor: Keyword.fetch!(options, :task_supervisor),
       window: Keyword.fetch!(options, :window),
       requests_per_second: Keyword.fetch!(options, :requests_per_second),
       max_in_flight: Keyword.fetch!(options, :max_in_flight),
       timeout: Keyword.fetch!(options, :timeout),
       redraw: Keyword.get(options, :redraw, &EventPosts.update_status_card/1),
       clock: Keyword.get(options, :clock, fn -> System.monotonic_time(:millisecond) end),
       send_after: Keyword.get(options, :send_after, &Process.send_after/3),
       cards: %{},
       redraws: %{},
       charges: [],
       wake: nil
     }}
  end

  @impl GenServer
  def handle_cast({:mark, event_id}, state) do
    now = state.clock.()

    card =
      Map.get(state.cards, event_id, %{started_at: nil, marked_at: nil, redraw: nil})

    card = %{card | marked_at: card.marked_at || now}
    {:noreply, start_due(%{state | cards: Map.put(state.cards, event_id, card)})}
  end

  @impl GenServer
  def handle_info({:wake, token}, %{wake: {token, _at}} = state),
    do: {:noreply, start_due(%{state | wake: nil})}

  # A wake set before a sooner one replaced it.
  def handle_info({:wake, _token}, state), do: {:noreply, state}

  def handle_info({ref, result}, %{redraws: redraws} = state)
      when is_map_key(redraws, ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, end_redraw(state, ref, result)}
  end

  def handle_info({:redraw_timeout, ref}, %{redraws: redraws} = state)
      when is_map_key(redraws, ref) do
    {_event_id, pid} = Map.fetch!(redraws, ref)
    Process.demonitor(ref, [:flush])
    Process.exit(pid, :kill)
    {:noreply, end_redraw(state, ref, :timed_out)}
  end

  # An exit signal from a process linked to the redraw's task, which no
  # catch sees, such as the task supervisor shutting down.
  def handle_info({:DOWN, ref, :process, _pid, reason}, %{redraws: redraws} = state)
      when is_map_key(redraws, ref),
      do: {:noreply, end_redraw(state, ref, {:exited, reason})}

  # The timeout of a redraw that ended in time, or the result of one
  # stopped for its timeout just as it ended.
  def handle_info({:redraw_timeout, _ref}, state), do: {:noreply, state}
  def handle_info({ref, _result}, state) when is_reference(ref), do: {:noreply, state}

  # No part of the edits sends anything else: logged by its shape, which
  # holds none of its values, rather than crash and drop every change
  # waiting to be redrawn.
  def handle_info(message, state) do
    Logger.warning(
      "The status card edits got a message they do not expect: #{Crash.shape(message)}"
    )

    {:noreply, state}
  end

  defp end_redraw(state, ref, result) do
    {{event_id, _pid}, redraws} = Map.pop!(state.redraws, ref)
    report(event_id, result, state)
    cards = Map.update!(state.cards, event_id, &%{&1 | redraw: nil})
    start_due(%{charge_extras(state, result) | cards: cards, redraws: redraws})
  end

  # A redraw was charged one request as it started: the requests it
  # reports beyond that one are charged as it ends. One that reports none
  # (it crashed, exited, was killed or returned outside its contract) is
  # charged its first alone.
  defp charge_extras(state, {:returned, {_result, %{requests: requests}}}) when requests > 1,
    do: %{state | charges: state.charges ++ [{state.clock.(), requests - 1}]}

  defp charge_extras(state, _result), do: state

  defp report(_event_id, {:returned, {:ok, %{requests: _requests}}}, _state), do: :ok

  defp report(
         event_id,
         {:returned, {{:error, failure} = returned, %{requests: _requests}}},
         _state
       ),
       do: log_failure(event_id, describe(failure, returned))

  defp report(event_id, {:returned, returned}, _state),
    do: log_failure(event_id, "it returned #{Crash.shape(returned)}")

  defp report(event_id, {:crashed, crash}, _state),
    do: log_failure(event_id, "it crashed", "\n" <> crash)

  defp report(event_id, {:exited, reason}, _state),
    do: log_failure(event_id, "it exited: #{Crash.shape(reason)}")

  defp report(event_id, {:not_started, reason}, _state),
    do: log_failure(event_id, "it could not start: #{Crash.shape(reason)}")

  defp report(event_id, :timed_out, state),
    do: log_failure(event_id, "it did not finish within #{state.timeout} ms")

  # Why a redraw failed, in words for the log; a failure drawing a post
  # does not describe, a bug in it, by the shape of what it `returned`.
  defp describe(failure, returned) do
    EventPosts.describe(failure)
  rescue
    FunctionClauseError -> "it returned #{Crash.shape(returned)}"
  end

  defp log_failure(event_id, why, details \\ "") do
    Logger.error(
      "Redrawing the status card of event #{event_id} after a change to its roster failed: " <>
        "#{why}. The next change to the event's roster redraws it." <> details
    )

    :telemetry.execute(@failure_telemetry_event, %{count: 1}, %{event_id: event_id})
  end

  # The span the budget counts Discord requests over, in milliseconds.
  @budget_span 1_000

  # Starts the redraw of every marked card whose window has passed, as
  # many as the cap and the bound on redraws in flight leave room for, the
  # oldest change first, then sets a wake for the next one due.
  defp start_due(state) do
    now = state.clock.()
    charges = Enum.filter(state.charges, fn {at, _requests} -> now - at < @budget_span end)

    state.cards
    |> Enum.filter(fn {_event_id, card} ->
      waiting?(card) and window_passed?(card, now, state.window)
    end)
    |> Enum.sort_by(fn {_event_id, card} -> card.marked_at end)
    |> Enum.take(max(min(budget_room(charges, state), flight_room(state)), 0))
    |> Enum.reduce(%{state | charges: charges}, fn {event_id, card}, state ->
      start_redraw(state, event_id, card, now)
    end)
    |> forget_quiet(now)
    |> set_wake(now)
  end

  # A card with no change waiting, no redraw in flight and its window
  # passed is forgotten.
  defp forget_quiet(state, now) do
    cards =
      Map.reject(state.cards, fn {_event_id, card} ->
        card.marked_at == nil and card.redraw == nil and window_passed?(card, now, state.window)
      end)

    %{state | cards: cards}
  end

  # Marked as changed, with no redraw in flight.
  defp waiting?(card), do: card.marked_at != nil and card.redraw == nil

  defp window_end(%{started_at: nil}, now, _window), do: now
  defp window_end(%{started_at: started_at}, _now, window), do: started_at + window

  # How many more redraws the budget lets start now, each charged one
  # request as it starts, given the `charges` within its span, and how
  # many more the bound lets be in flight.
  defp budget_room(charges, state), do: state.requests_per_second - charged(charges)
  defp flight_room(state), do: state.max_in_flight - map_size(state.redraws)

  defp charged(charges), do: Enum.sum_by(charges, fn {_at, requests} -> requests end)

  # When the budget next leaves room for a redraw's one request: now, or
  # when enough of the requests charged within the span, oldest first,
  # have left it.
  defp slot_free_at(%{charges: charges, requests_per_second: budget}, now) do
    over = charged(charges) - (budget - 1)

    if over <= 0, do: now, else: freed_at(charges, over)
  end

  # When the oldest `charges` that add up to `over` requests have all
  # left the span.
  defp freed_at([{at, requests} | _later], over) when requests >= over, do: at + @budget_span
  defp freed_at([{_at, requests} | later], over), do: freed_at(later, over - requests)

  defp window_passed?(%{started_at: nil}, _now, _window), do: true
  defp window_passed?(%{started_at: started_at}, now, window), do: now - started_at >= window

  # A redraw that cannot start (its task supervisor down for a moment)
  # fails as any other, and counts for its card's window and the cap.
  defp start_redraw(state, event_id, card, now) do
    state = %{state | charges: state.charges ++ [{now, 1}]}

    :telemetry.execute(@start_telemetry_event, %{lag: now - card.marked_at}, %{
      event_id: event_id,
      discord_server_id: nil
    })

    case spawn_redraw(state, event_id) do
      {:ok, %Task{ref: ref, pid: pid}} ->
        state.send_after.(self(), {:redraw_timeout, ref}, state.timeout)
        card = %{card | started_at: now, marked_at: nil, redraw: ref}

        %{
          state
          | cards: Map.put(state.cards, event_id, card),
            redraws: Map.put(state.redraws, ref, {event_id, pid})
        }

      {:not_started, reason} ->
        report(event_id, {:not_started, reason}, state)
        card = %{card | started_at: now, marked_at: nil}
        %{state | cards: Map.put(state.cards, event_id, card)}
    end
  end

  defp spawn_redraw(state, event_id) do
    redraw = state.redraw

    {:ok,
     Task.Supervisor.async_nolink(state.task_supervisor, fn -> run_redraw(redraw, event_id) end)}
  catch
    :exit, reason -> {:not_started, exit_reason(reason)}
  end

  # A call's exit carries the call: its own reason is the one to log.
  defp exit_reason({reason, {module, function, args}})
       when is_atom(module) and is_atom(function) and is_list(args),
       do: reason

  defp exit_reason(reason), do: reason

  # Sets a wake for the next instant something is due: a waiting card's
  # window passes with a slot free under the cap, or a quiet card's window
  # passes, which forgets it. A card in flight is seen to when its redraw
  # ends. A wake already due by then is kept; a later one is replaced, and
  # its message ignored when it comes.
  defp set_wake(state, now) do
    {waiting, quiet} =
      state.cards
      |> Map.values()
      |> Enum.filter(&(&1.redraw == nil))
      |> Enum.split_with(&waiting?/1)

    # With every redraw slot in flight taken, the next one to end starts
    # the next card, with no wake.
    next_start =
      case {flight_room(state), Enum.map(waiting, &window_end(&1, now, state.window))} do
        {0, _window_ends} -> []
        {_room, []} -> []
        {_room, window_ends} -> [max(Enum.min(window_ends), slot_free_at(state, now))]
      end

    next =
      quiet
      |> Enum.map(&window_end(&1, now, state.window))
      |> Enum.concat(next_start)
      |> Enum.min(fn -> nil end)

    case {next, state.wake} do
      {nil, _wake} ->
        state

      {next, {_token, at}} when at <= next ->
        state

      {next, _wake} ->
        token = make_ref()
        state.send_after.(self(), {:wake, token}, max(next - now, 0))
        %{state | wake: {token, next}}
    end
  end

  # Inside the redraw's task: a raise, throw or exit becomes a result, so
  # it is logged once, here, rather than as a task crash report too,
  # formatted without the arguments of its stack frames.
  defp run_redraw(redraw, event_id) do
    {:returned, redraw.(event_id)}
  catch
    kind, reason -> {:crashed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end
end
