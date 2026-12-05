defmodule Bot.Discord.FakeShardSession do
  @moduledoc """
  A stand-in for Nostrum's shard session, `Nostrum.Shard.Session`, for the
  tests of `Bot.Discord.Infrastructure.NostrumGatewaySessions`: a
  `:gen_statem` whose `:sys.get_state/2` is the name of its state and its
  `Nostrum.Struct.WSState`, as the real one's is.

  `{:blocked, ws_state}` starts one that never answers, as a real session
  does while it waits in Nostrum's connection queue on entering the
  disconnected state.
  """

  @behaviour :gen_statem

  alias Nostrum.Struct.WSState

  @spec child_spec({atom(), WSState.t()} | {:blocked, WSState.t()}) :: Supervisor.child_spec()
  def child_spec(session) do
    %{
      id: Nostrum.Shard.Session,
      start: {:gen_statem, :start_link, [__MODULE__, session, []]}
    }
  end

  @impl :gen_statem
  def callback_mode, do: :handle_event_function

  @impl :gen_statem
  def init({:blocked, ws_state}),
    do: {:ok, :disconnected, ws_state, {:next_event, :internal, :wait_in_queue}}

  def init({state_name, ws_state}), do: {:ok, state_name, ws_state}

  @impl :gen_statem
  def handle_event(:internal, :wait_in_queue, _state_name, _ws_state) do
    receive do
      :never_sent -> :keep_state_and_data
    end
  end
end
