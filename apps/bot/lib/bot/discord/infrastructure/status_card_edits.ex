defmodule Bot.Discord.Infrastructure.StatusCardEdits do
  @moduledoc """
  Coalesces the redraws of status cards, one card per event.
  """

  use GenServer

  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.EventPosts

  require Logger

  @typedoc "The options it starts with."
  @type option ::
          {:name, GenServer.name()}
          | {:task_supervisor, Supervisor.supervisor()}
          | {:window, pos_integer()}
          | {:max_per_second, pos_integer()}
          | {:timeout, pos_integer()}
          | {:redraw, (String.t(), term() -> term())}
          | {:clock, (-> integer())}
          | {:send_after, (pid(), term(), non_neg_integer() -> reference())}

  @failure_telemetry_event [:bot, :status_card, :redraw, :failure]

  @doc """
  The `:telemetry` event emitted once per failed redraw, with the
  measurement `count` (1) and the metadata `event_id`.
  """
  @spec failure_telemetry_event() :: [:bot | :status_card | :redraw | :failure, ...]
  def failure_telemetry_event, do: @failure_telemetry_event

  @doc "Starts the status card edits with `options`."
  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options) do
    {name, options} = Keyword.pop(options, :name)
    GenServer.start_link(__MODULE__, options, if(name, do: [name: name], else: []))
  end

  @doc """
  Marks the status card of the event `event_id` as changed, for the
  status card edits `server`, those running under this module's name by
  default.
  """
  @spec mark(GenServer.server(), String.t()) :: :ok
  def mark(server \\ __MODULE__, event_id), do: GenServer.cast(server, {:mark, event_id})

  @impl GenServer
  def init(options) do
    defaults = %{
      redraw: &EventPosts.draw/2,
      clock: fn -> System.monotonic_time(:millisecond) end,
      send_after: &Process.send_after/3
    }

    {:ok,
     defaults
     |> Map.merge(Map.new(options))
     |> Map.merge(%{cards: %{}, redraws: %{}, started: [], wake: nil})}
  end

  @impl GenServer
  def handle_cast({:mark, event_id}, state) do
    now = state.clock.()

    card =
      Map.get(state.cards, event_id, %{started_at: nil, marked_at: nil, redraw: nil, sent: nil})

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

  defp end_redraw(state, ref, result) do
    {{event_id, _pid}, redraws} = Map.pop!(state.redraws, ref)
    report(event_id, result, state)
    cards = Map.update!(state.cards, event_id, &ended(&1, result))
    start_due(%{state | cards: cards, redraws: redraws})
  end

  defp report(_event_id, {:ok, _sent_card}, _state), do: :ok

  defp report(event_id, {:error, failure}, _state),
    do: log_failure(event_id, EventPosts.describe(failure))

  defp report(event_id, {:crashed, crash}, _state),
    do: log_failure(event_id, "it crashed", "\n" <> crash)

  defp report(event_id, {:exited, reason}, _state),
    do: log_failure(event_id, "it exited: #{Crash.shape(reason)}")

  defp report(event_id, :timed_out, state),
    do: log_failure(event_id, "it did not finish within #{state.timeout} ms")

  defp log_failure(event_id, why, details \\ "") do
    Logger.error(
      "Redrawing the forum post of event #{event_id} after a change to its roster failed: " <>
        "#{why}. The next change to the event's roster, or the organizer's Refresh on the " <>
        "setup card, redraws it." <> details
    )

    :telemetry.execute(@failure_telemetry_event, %{count: 1}, %{event_id: event_id})
  end

  defp ended(card, {:ok, sent_card}), do: %{card | redraw: nil, sent: sent_card}
  defp ended(card, _failed), do: %{card | redraw: nil, sent: nil}

  # The span the bot-wide cap counts redraws over, in milliseconds.
  @cap_span 1_000

  # Starts the redraw of every marked card whose window has passed, as
  # many as the cap leaves room for, the oldest change first, then sets a
  # wake for the next one due.
  defp start_due(state) do
    now = state.clock.()
    started = Enum.filter(state.started, &(now - &1 < @cap_span))

    state.cards
    |> Enum.filter(fn {_event_id, card} ->
      waiting?(card) and window_passed?(card, now, state.window)
    end)
    |> Enum.sort_by(fn {_event_id, card} -> card.marked_at end)
    |> Enum.take(max(state.max_per_second - length(started), 0))
    |> Enum.reduce(%{state | started: started}, fn {event_id, card}, state ->
      start_redraw(state, event_id, card, now)
    end)
    |> forget_quiet(now)
    |> set_wake(now)
  end

  # A card with no change waiting, no redraw in flight and its window
  # passed is forgotten, the status card it sent included.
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

  # When the cap next leaves room for a redraw: now, or when the oldest
  # redraw started within the span leaves it.
  defp slot_free_at(%{started: started, max_per_second: cap}, now) do
    if length(started) < cap, do: now, else: hd(started) + @cap_span
  end

  defp window_passed?(%{started_at: nil}, _now, _window), do: true
  defp window_passed?(%{started_at: started_at}, now, window), do: now - started_at >= window

  defp start_redraw(state, event_id, card, now) do
    redraw = state.redraw
    sent_card = card.sent

    %Task{ref: ref, pid: pid} =
      Task.Supervisor.async_nolink(state.task_supervisor, fn ->
        run_redraw(redraw, event_id, sent_card)
      end)

    state.send_after.(self(), {:redraw_timeout, ref}, state.timeout)

    card = %{card | started_at: now, marked_at: nil, redraw: ref}

    %{
      state
      | cards: Map.put(state.cards, event_id, card),
        redraws: Map.put(state.redraws, ref, {event_id, pid}),
        started: state.started ++ [now]
    }
  end

  # The next instant something is due: a waiting card's window passes
  # with a slot free under the cap, or a quiet card's window passes, which
  # forgets it.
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
  defp run_redraw(redraw, event_id, sent_card) do
    redraw.(event_id, sent_card)
  catch
    kind, reason -> {:crashed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end
end
