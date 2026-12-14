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
  session is in the `:connected` state, on the connection
  `previous_connections` gives for its shard, sent a heartbeat no more than
  two heartbeat intervals before `now`, and had it acknowledged.

  The connected state alone proves little in Nostrum (0.10 and 0.11 alike). A session enters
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
  A session that sends no heartbeat, such as one Discord closes after
  IDENTIFY, stops counting two intervals after the last one it sent.

  A heartbeat sent on a connection Discord then closes stays recent, and
  the next upgrade counts as its acknowledgement. So a bot that loses its
  token while connected, which Nostrum resumes at once and Discord closes
  with 4004 within a second, again and again, would sometimes count. Every
  reconnect opens a new gun connection (`WSState.conn`), so a session counts
  only on the connection the previous check saw it on: the caller gives the
  `connections/1` of the previous check's sessions. A connection that lives
  less than the time between two checks never counts, and a new one, after
  a first connect or a resume, counts from the second check that sees it.
  Until its own first heartbeat, a resumed connection counts on the last
  heartbeat of the connection before it.
  """
  @spec connected?([session()], connections(), DateTime.t()) :: boolean()
  def connected?(sessions, previous_connections, now),
    do: Enum.any?(sessions, &session_connected?(&1, previous_connections, now))

  # Nostrum enters the connected state on the websocket upgrade, before
  # Discord's HELLO gives the heartbeat interval, and sends its first
  # heartbeat up to one interval after HELLO.
  defp session_connected?({:connected, %WSState{last_heartbeat_send: nil}}, _previous, _now),
    do: false

  # The acknowledgement comes after the heartbeat, so it is no older than
  # the heartbeat and needs no age limit of its own.
  defp session_connected?({:connected, %WSState{} = ws_state}, previous_connections, now) do
    same_connection? = Map.fetch(previous_connections, ws_state.shard_num) == {:ok, ws_state.conn}
    send_age_ms = DateTime.diff(now, ws_state.last_heartbeat_send, :millisecond)

    acknowledged? =
      DateTime.compare(ws_state.last_heartbeat_ack, ws_state.last_heartbeat_send) != :lt

    same_connection? and acknowledged? and send_age_ms <= 2 * ws_state.heartbeat_interval
  end

  defp session_connected?({_state_name, _ws_state}, _previous, _now), do: false
end
