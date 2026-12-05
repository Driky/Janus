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

  @doc """
  Whether the bot counts as connected to the gateway at `now`: at least one
  session is in the `:connected` state and had its last heartbeat
  acknowledged no more than two heartbeat intervals before `now`.

  Nostrum sends a heartbeat every interval and reconnects when the previous
  one went unacknowledged, so a working session's last acknowledgement is
  never much older than two intervals.
  """
  @spec connected?([session()], DateTime.t()) :: boolean()
  def connected?(sessions, now), do: Enum.any?(sessions, &session_connected?(&1, now))

  # Nostrum enters the connected state on the websocket upgrade, before
  # Discord's HELLO gives the heartbeat interval, and sends its first
  # heartbeat up to one interval after HELLO.
  defp session_connected?({:connected, %WSState{last_heartbeat_send: nil}}, _now), do: false

  defp session_connected?({:connected, %WSState{} = ws_state}, now) do
    send_age_ms = DateTime.diff(now, ws_state.last_heartbeat_send, :millisecond)
    ack_age_ms = DateTime.diff(now, ws_state.last_heartbeat_ack, :millisecond)

    acknowledged? =
      DateTime.compare(ws_state.last_heartbeat_ack, ws_state.last_heartbeat_send) != :lt

    acknowledged? and send_age_ms <= 2 * ws_state.heartbeat_interval and
      ack_age_ms <= 2 * ws_state.heartbeat_interval
  end

  defp session_connected?({_state_name, _ws_state}, _now), do: false
end
