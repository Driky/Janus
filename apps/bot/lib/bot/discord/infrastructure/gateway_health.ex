defmodule Bot.Discord.Infrastructure.GatewayHealth do
  @moduledoc """
  Decides from the state of Nostrum's shard sessions whether the bot is
  connected to Discord's gateway. Pure: the sessions and the current time
  are given, so the rule is tested without Nostrum running.
  """

  alias Nostrum.Struct.WSState

  @typedoc """
  A shard session as `:sys.get_state/1` returns it: the name of the state
  its state machine is in, and its websocket state.
  """
  @type session :: {state_name :: atom(), WSState.t()}

  @doc "Whether the bot counts as connected to the gateway at `now`."
  @spec connected?([session()], DateTime.t()) :: boolean()
  def connected?(sessions, _now), do: Enum.any?(sessions, &match?({:connected, _ws_state}, &1))
end
