defmodule Bot.Discord.Infrastructure.StatusCardEdits do
  @moduledoc """
  The status card edits: they batch the redraws of status cards, so busy
  events stay within Discord's rate limits (see the rate-limit spike,
  `docs/spikes/status-card-edit-rate.md`), and share a budget of Discord
  requests fairly across Discord servers. One process for the whole bot,
  keeping each card by its event's ID.

  A change to an event only marks its card as changed (`mark/2`), and the
  caller goes on at once. A card with no redraw started in the last
  `:window` is redrawn at once; otherwise its redraw is due one window
  after the previous one started: the first change after a quiet spell
  shows at once, and a card that keeps changing is redrawn once a window
  at most, never held back until the changes stop, as a debounce would. A
  redraw updates the event's status card from the event as the server
  gives it when it runs
  (`Bot.Discord.Infrastructure.EventPosts.update_status_card/2`), so every
  change marked before it started is in it, however late it starts. It is
  one Discord request, the card's edit, and two more when Discord closed
  the post for quiet (the refused edit has the post reopened, then the
  card edited again); an event with no post recorded has its whole post
  drawn instead, six requests when it creates the post, unless every
  change the redraw is for is a change to the place (`mark_place/2`),
  which leaves it to publishing's handler. A change to the counts, the
  date poll's tally or the place (`RosterChanged`, `ParticipationDeclined`,
  `AvailabilitySubmitted`, `AvailabilityChanged`, `PlaceSet`) never changes
  the post's title or tag, and creates no post, so a redraw neither retitles
  nor retags the post nor sweeps the forum for duplicates. A card has at most
  one redraw in flight: a change marked meanwhile is picked up by the next,
  due one window after the one in flight started, or at once when it ends if
  that is later. A mark stays until a redraw of its card starts, so no change
  is lost while the card waits.

  The redraws share a budget of `:requests_per_second` Discord requests in
  any second, counted over the last second as it slides. A redraw starts
  only when the budget has room for one request, which it is charged as
  it starts, and reports the requests it made, counted at the ports it
  ran through (see `Bot.Discord.Infrastructure.RedrawTally`); those beyond
  the first are charged as it ends, so later starts wait for them. So a
  second may briefly exceed the budget by the extra requests of the
  redraws in flight, which only a closed post, an event with no post
  recorded or one whose status or date poll changed during the redraw
  makes. A redraw that reports nothing (it crashed, exited, was
  killed for its timeout, could not start or returned outside its
  contract) is charged its first request alone. The server's calls are no
  Discord requests and are not charged.

  When the budget is short, the cards due take turns: round robin over
  the Discord servers that have a card due, and within one Discord server
  the oldest change first, by the time each card was first marked since
  its last redraw started. The edits learn an event's Discord server from
  its redraw, which reports the Discord server of the event it read, and
  keep it for `:discord_server_retention` after the card last changed, so
  a card that goes quiet and busy again within it takes its Discord
  server's turns at once. A card whose Discord server they do not know
  (its first redraw since the bot started, or since they forgot it) waits
  in a lane of its own, which takes its turn as one Discord server does:
  a burst of cards new to the bot shares that lane for their first
  redraw. Each redraw started emits the `:telemetry` event
  `start_telemetry_event/0`, with how long its change waited.

  At one request a redraw, a budget of 20 keeps about 40 constantly busy
  cards at full speed, one redraw every window each. Beyond that each card
  is redrawn less often, about every (busy cards / 20) seconds, always
  with the latest state, the Discord servers taking turns, so one Discord
  server's burst delays another's cards by no more than its fair share.

  Nothing bounds the redraws in flight but the budget's starts times how
  long a redraw runs, at most `:timeout`: 20 starts a second at 0.5
  seconds a redraw keep about 10 in flight. A card never has two, so the
  redraws of a Discord server whose routes Nostrum slows delay only that
  Discord server's cards, whose next redraws wait for them to end, and
  never the starts of another Discord server's cards, which keep taking
  their turns. Nostrum queues the requests of each route apart, a forum
  post's edits on a key of their own, so a slow route delays only the
  requests queued behind it; a 429, though, pauses every request of the
  bot until it passes, whichever Discord server it came from. A redraw
  killed for its timeout may leave requests queued in Nostrum, which
  still go out after it, uncharged.

  A redraw always edits the card: the edits cannot know what it shows
  without reading it through Nostrum, which would share the edits' rate
  limit key, and other writers edit it too (the drawing of the whole post,
  on publishing and on the setup card's Refresh and Publish, which run
  outside the budget; a second bot during a deploy). A redraw may race
  such a writer's edit of the same card, but each reads the event when it
  runs, so the next change to the counts, the tally or the place, or Refresh,
  leaves the card right. A card is forgotten once it is quiet: no change
  waiting, no redraw in flight and its window passed. So the edits hold only
  the busy cards. An event's Discord server is dropped the next time the
  edits handle a mark, a wake they set or the end of a redraw once the
  retention passed with no change to its card, so a bot that has gone idle
  keeps the last ones until its next activity.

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
  the event's counts, tally or place, or the organizer's Refresh on the setup
  card, which draws the whole post, redraws the card. A change marked
  while the failed redraw was in flight is still redrawn after it.

  The edits hold their marks in memory only. A change marked but not yet
  redrawn when the bot stops (a deploy, a crash) is not redrawn until the
  next change to the event's counts, tally or place, or the organizer's
  Refresh, since the stream's checkpoint has moved past the domain event that
  marked it. `Bot.Discord.Infrastructure.StatusCardEditsSupervisor` starts
  them, under this module's name, with the task supervisor of their redraws;
  `Bot.Application` starts it before the domain event stream.
  """

  use GenServer

  alias Bot.Discord.Application.DrawEventPost
  alias Bot.Discord.Application.UpdateStatusCard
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
  - `:timeout`: how long a redraw may run, in milliseconds.
  - `:discord_server_retention`: how long the edits keep an event's
    Discord server after its card last changed, in milliseconds.
  - `:redraw`: redraws the status card of an event, doing for an event
    with no post recorded what its second argument says
    (`Bot.Discord.Application.UpdateStatusCard.missing_post/0`), and
    gives its result with the Discord requests it made and the Discord
    server of the event it read (`Bot.Discord.Infrastructure.RedrawTally.t/0`);
    `Bot.Discord.Infrastructure.EventPosts.update_status_card/2` by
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
          | {:timeout, pos_integer()}
          | {:discord_server_retention, pos_integer()}
          | {:redraw,
             (String.t(), UpdateStatusCard.missing_post() ->
                {:ok | {:error, DrawEventPost.failure()}, RedrawTally.t()})}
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
  restart, the change is logged as a warning, and not redrawn until the
  next change to the event's counts, tally or place, or the organizer's
  Refresh.
  """
  @spec mark(GenServer.server(), String.t()) :: :ok
  def mark(server \\ __MODULE__, event_id), do: mark_changed(server, event_id, :draw)

  @doc """
  Marks the status card of the event `event_id` as changed by a change to
  its place, as `mark/2` does, except that its redraw leaves an event
  with no post recorded to publishing's handler, which draws it, rather
  than draw its post: a draft's place is set before its publishing, and
  a bot behind on the stream would otherwise race publishing's handler
  to create the post.
  """
  @spec mark_place(GenServer.server(), String.t()) :: :ok
  def mark_place(server \\ __MODULE__, event_id), do: mark_changed(server, event_id, :leave)

  defp mark_changed(server, event_id, missing_post) do
    # A cast to a name no process holds is dropped silently. The edits may
    # still stop between this check and the cast, a window too narrow to
    # guard.
    if GenServer.whereis(server) do
      GenServer.cast(server, {:mark, event_id, missing_post})
    else
      Logger.warning(
        "The status card edits are not running, so the status card of event #{event_id} " <>
          "is not redrawn after this change to its counts, tally or place: the next change " <>
          "to the event's counts, tally or place, or the organizer's Refresh of its setup card, " <>
          "redraws it."
      )
    end
  end

  # Each card: when its last redraw started; when it was first marked
  # since, while a change waits; when it was last marked; the reference
  # of its redraw in flight; and what its next redraw does for an event
  # with no post recorded (`:draw` once a change marked since asks it).
  # Each redraw in flight, by its task's reference: its card's event ID
  # and its task's pid. The
  # requests charged to the budget in the last second, each as the
  # instant it was charged and how many, oldest first. The Discord server
  # of each event a redraw reported one for, with when its card last
  # changed, until the retention passes. The lane served last in the
  # turns, `{:lane, lane}`, nil before any. The one wake set, if any: its
  # token and when it is due.
  @impl GenServer
  def init(options) do
    {:ok,
     %{
       task_supervisor: Keyword.fetch!(options, :task_supervisor),
       window: Keyword.fetch!(options, :window),
       requests_per_second: Keyword.fetch!(options, :requests_per_second),
       timeout: Keyword.fetch!(options, :timeout),
       discord_server_retention: Keyword.fetch!(options, :discord_server_retention),
       redraw: Keyword.get(options, :redraw, &EventPosts.update_status_card/2),
       clock: Keyword.get(options, :clock, fn -> System.monotonic_time(:millisecond) end),
       send_after: Keyword.get(options, :send_after, &Process.send_after/3),
       cards: %{},
       redraws: %{},
       charges: [],
       discord_servers: %{},
       turn: nil,
       wake: nil
     }}
  end

  @impl GenServer
  def handle_cast({:mark, event_id, missing_post}, state) do
    now = state.clock.()
    state = forget_stale_discord_servers(state, now)

    card =
      Map.get(state.cards, event_id, %{
        started_at: nil,
        marked_at: nil,
        changed_at: nil,
        redraw: nil,
        missing_post: missing_post
      })

    card = %{
      card
      | marked_at: card.marked_at || now,
        changed_at: now,
        missing_post: merged_missing_post(card, missing_post)
    }

    discord_servers =
      case Map.fetch(state.discord_servers, event_id) do
        {:ok, {discord_server_id, _changed_at}} ->
          Map.put(state.discord_servers, event_id, {discord_server_id, now})

        :error ->
          state.discord_servers
      end

    {:noreply,
     start_due(%{
       state
       | cards: Map.put(state.cards, event_id, card),
         discord_servers: discord_servers
     })}
  end

  # The changes a redraw is for, marked since the card's last redraw
  # started: a change to the roster draws an event's missing post, so
  # once one of them asks for it, the redraw draws it.
  defp merged_missing_post(%{marked_at: nil}, missing_post), do: missing_post
  defp merged_missing_post(%{missing_post: :draw}, _missing_post), do: :draw
  defp merged_missing_post(_card, missing_post), do: missing_post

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

    state
    |> charge_extras(result)
    |> learn_discord_server(event_id, result)
    |> Map.merge(%{cards: cards, redraws: redraws})
    |> start_due()
  end

  # The Discord server of the event the redraw read, which places its card
  # in the turns from now on, kept from the card's last change.
  defp learn_discord_server(
         state,
         event_id,
         {:returned, {_result, %{discord_server_id: discord_server_id}}}
       )
       when is_binary(discord_server_id) do
    changed_at = Map.fetch!(state.cards, event_id).changed_at

    %{
      state
      | discord_servers: Map.put(state.discord_servers, event_id, {discord_server_id, changed_at})
    }
  end

  defp learn_discord_server(state, _event_id, _result), do: state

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
      "Redrawing the status card of event #{event_id} after a change to its counts, " <>
        "tally or place failed: #{why}. The next change to the event's counts, tally or " <>
        "place, or the organizer's Refresh of its setup card, redraws it." <>
        details
    )

    :telemetry.execute(@failure_telemetry_event, %{count: 1}, %{event_id: event_id})
  end

  # The span the budget counts Discord requests over, in milliseconds.
  @budget_span 1_000

  # Starts the redraw of every marked card whose window has passed, as
  # many as the budget leaves room for, the Discord servers taking turns,
  # the oldest change first within each, then sets a wake for the next
  # one due.
  defp start_due(state) do
    now = state.clock.()
    charges = Enum.filter(state.charges, fn {at, _requests} -> now - at < @budget_span end)
    state = forget_stale_discord_servers(%{state | charges: charges}, now)

    lanes =
      state.cards
      |> Enum.filter(fn {_event_id, card} ->
        waiting?(card) and window_passed?(card, now, state.window)
      end)
      |> Enum.group_by(fn {event_id, _card} -> discord_server(state, event_id) end)
      |> Map.new(fn {lane, cards} ->
        {lane, Enum.sort_by(cards, fn {event_id, card} -> {card.marked_at, event_id} end)}
      end)

    state
    |> take_turns(lanes, budget_room(charges, state), now)
    |> forget_quiet(now)
    |> set_wake(now)
  end

  # The Discord server of the event `event_id`, nil while unknown.
  defp discord_server(state, event_id) do
    case Map.fetch(state.discord_servers, event_id) do
      {:ok, {discord_server_id, _changed_at}} -> discord_server_id
      :error -> nil
    end
  end

  # Forgets the Discord server of every event whose card has not changed
  # within the retention.
  defp forget_stale_discord_servers(state, now) do
    discord_servers =
      Map.reject(state.discord_servers, fn {_event_id, {_discord_server_id, changed_at}} ->
        now - changed_at >= state.discord_server_retention
      end)

    %{state | discord_servers: discord_servers}
  end

  # Starts the oldest card of the next lane in turn, a Discord server or
  # the lane of the cards whose Discord server is not known (nil), while
  # the budget has `room` and a lane has a card due.
  defp take_turns(state, lanes, room, _now) when room <= 0 or map_size(lanes) == 0, do: state

  defp take_turns(state, lanes, room, now) do
    lane = next_lane(Map.keys(lanes), state.turn)
    [{event_id, card} | later] = Map.fetch!(lanes, lane)
    state = %{start_redraw(state, event_id, card, now) | turn: {:lane, lane}}
    lanes = if later == [], do: Map.delete(lanes, lane), else: Map.put(lanes, lane, later)
    take_turns(state, lanes, room - 1, now)
  end

  # Round robin: the first of the `lanes` after the one served last, in
  # their order (the lane of unknown Discord servers, nil, first), or the
  # first of them when none comes after it or none was served yet.
  defp next_lane(lanes, turn) do
    [first | _later] = sorted = Enum.sort(lanes)

    case turn do
      {:lane, last} -> Enum.find(sorted, first, &(&1 > last))
      nil -> first
    end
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
  # request as it starts, given the `charges` within its span.
  defp budget_room(charges, state), do: state.requests_per_second - charged(charges)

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
  # fails as any other, and counts for its card's window and the budget.
  defp start_redraw(state, event_id, card, now) do
    state = %{state | charges: state.charges ++ [{now, 1}]}

    :telemetry.execute(@start_telemetry_event, %{lag: now - card.marked_at}, %{
      event_id: event_id,
      discord_server_id: discord_server(state, event_id)
    })

    case spawn_redraw(state, event_id, card.missing_post) do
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

  defp spawn_redraw(state, event_id, missing_post) do
    redraw = state.redraw

    {:ok,
     Task.Supervisor.async_nolink(state.task_supervisor, fn ->
       run_redraw(redraw, event_id, missing_post)
     end)}
  catch
    :exit, reason -> {:not_started, exit_reason(reason)}
  end

  # A call's exit carries the call: its own reason is the one to log.
  defp exit_reason({reason, {module, function, args}})
       when is_atom(module) and is_atom(function) and is_list(args),
       do: reason

  defp exit_reason(reason), do: reason

  # Sets a wake for the next instant something is due: a waiting card's
  # window passes with room for a request in the budget, or a quiet card's
  # window passes, which forgets it. A card in flight is seen to when its redraw
  # ends. A wake already due by then is kept; a later one is replaced, and
  # its message ignored when it comes.
  defp set_wake(state, now) do
    {waiting, quiet} =
      state.cards
      |> Map.values()
      |> Enum.filter(&(&1.redraw == nil))
      |> Enum.split_with(&waiting?/1)

    next_start =
      case Enum.map(waiting, &window_end(&1, now, state.window)) do
        [] -> []
        window_ends -> [max(Enum.min(window_ends), slot_free_at(state, now))]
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
  defp run_redraw(redraw, event_id, missing_post) do
    {:returned, redraw.(event_id, missing_post)}
  catch
    kind, reason -> {:crashed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end
end
