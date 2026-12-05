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

  @typedoc """
  The gun connection each shard session was on when a check read the
  sessions, by shard number. A session between two connections has none.
  """
  @type connections :: %{optional(WSState.shard_num()) => WSState.conn() | nil}

  @doc """
  The connection each of `sessions` is on, to give the next check as its
  previous connections.
  """
  @spec connections([session()]) :: connections()
  def connections(sessions) do
    Map.new(sessions, fn {_state_name, ws_state} -> {ws_state.shard_num, ws_state.conn} end)
  end

  @doc """
  Whether the bot counts as connected to the gateway at `now`: at least one
  session is in the `:connected` state, sent a heartbeat no more than two
  heartbeat intervals before `now`, and had it acknowledged.

  The connected state alone proves little in Nostrum 0.10. A session enters
  it on the websocket upgrade, before Discord's HELLO, IDENTIFY and READY,
  and the upgrade sets `last_heartbeat_ack` to the current time as if
  Discord had acknowledged a heartbeat. Nostrum also reconnects on every
  close code, an invalid token's 4004 included, so a bot whose token was
  reset loops on upgrade, HELLO, IDENTIFY and close, with a fresh
  `last_heartbeat_ack` on every pass. Only a heartbeat sent is Nostrum's
  own act, and only Discord's acknowledgement moves `last_heartbeat_ack`
  past it.

  Nostrum sends its first heartbeat after a random delay of up to one
  interval after HELLO, then one every interval, and reconnects when the
  previous one went unacknowledged. So a working session's last heartbeat
  is at most one interval old, and two leave room for a slow round trip.
  A resumed connection keeps counting on the last heartbeat of the
  connection before it until its own first heartbeat, so a resume of a few
  seconds does not count as a loss. A session that sends no heartbeat, such
  as one Discord closes after IDENTIFY, stops counting two intervals after
  the last one it sent.
  """
  @spec connected?([session()], connections(), DateTime.t()) :: boolean()
  def connected?(sessions, _previous_connections, now),
    do: Enum.any?(sessions, &session_connected?(&1, now))

  # Nostrum enters the connected state on the websocket upgrade, before
  # Discord's HELLO gives the heartbeat interval, and sends its first
  # heartbeat up to one interval after HELLO.
  defp session_connected?({:connected, %WSState{last_heartbeat_send: nil}}, _now), do: false

  # The acknowledgement comes after the heartbeat, so it is no older than
  # the heartbeat and needs no age limit of its own.
  defp session_connected?({:connected, %WSState{} = ws_state}, now) do
    send_age_ms = DateTime.diff(now, ws_state.last_heartbeat_send, :millisecond)

    acknowledged? =
      DateTime.compare(ws_state.last_heartbeat_ack, ws_state.last_heartbeat_send) != :lt

    acknowledged? and send_age_ms <= 2 * ws_state.heartbeat_interval
  end

  defp session_connected?({_state_name, _ws_state}, _now), do: false
end
