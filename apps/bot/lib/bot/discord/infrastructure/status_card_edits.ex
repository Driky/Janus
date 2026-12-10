defmodule Bot.Discord.Infrastructure.StatusCardEdits do
  @moduledoc """
  Coalesces the redraws of status cards, one card per event.
  """

  use GenServer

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

  @doc "Starts the status card edits with `options`."
  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options) do
    {name, options} = Keyword.pop(options, :name)
    GenServer.start_link(__MODULE__, options, if(name, do: [name: name], else: []))
  end

  @doc "Marks the status card of the event `event_id` as changed."
  @spec mark(GenServer.server(), String.t()) :: :ok
  def mark(server, event_id), do: GenServer.cast(server, {:mark, event_id})

  @impl GenServer
  def init(options),
    do: {:ok, options |> Map.new() |> Map.merge(%{cards: %{}, redraws: %{}, wake: nil})}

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
    {event_id, redraws} = Map.pop!(redraws, ref)
    cards = Map.update!(state.cards, event_id, &ended(&1, result))
    {:noreply, start_due(%{state | cards: cards, redraws: redraws})}
  end

  defp ended(card, {:ok, sent_card}), do: %{card | redraw: nil, sent: sent_card}
  defp ended(card, _failed), do: %{card | redraw: nil}

  # Starts the redraw of every marked card whose window has passed, then
  # sets a wake for the next one due.
  defp start_due(state) do
    now = state.clock.()

    state.cards
    |> Enum.filter(fn {_event_id, card} ->
      waiting?(card) and window_passed?(card, now, state.window)
    end)
    |> Enum.reduce(state, fn {event_id, card}, state ->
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

  defp window_passed?(%{started_at: nil}, _now, _window), do: true
  defp window_passed?(%{started_at: started_at}, now, window), do: now - started_at >= window

  defp start_redraw(state, event_id, card, now) do
    redraw = state.redraw
    sent_card = card.sent

    %Task{ref: ref} =
      Task.Supervisor.async_nolink(state.task_supervisor, fn -> redraw.(event_id, sent_card) end)

    card = %{card | started_at: now, marked_at: nil, redraw: ref}

    %{
      state
      | cards: Map.put(state.cards, event_id, card),
        redraws: Map.put(state.redraws, ref, event_id)
    }
  end

  defp set_wake(state, now) do
    next =
      state.cards
      |> Map.values()
      |> Enum.filter(&(&1.redraw == nil))
      |> Enum.map(&(&1.started_at + state.window))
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
end
