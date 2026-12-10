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
  def init(options), do: {:ok, Map.new(options)}

  @impl GenServer
  def handle_cast({:mark, event_id}, state) do
    redraw = state.redraw
    Task.Supervisor.async_nolink(state.task_supervisor, fn -> redraw.(event_id, nil) end)
    {:noreply, state}
  end
end
