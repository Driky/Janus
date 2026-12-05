defmodule Bot.Discord.Infrastructure.GatewayHealthTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.GatewayHealth
  alias Nostrum.Struct.WSState

  # The heartbeat interval Discord's HELLO usually gives, in milliseconds.
  @heartbeat_interval 41_250

  # Unless a test says otherwise, the previous check saw each session on the
  # connection it is on now: GatewayHealth.connections(sessions).

  test "counts a connected session whose last heartbeat was just acknowledged as connected" do
    now = ~U[2026-12-05 12:00:00.000Z]
    sent_at = ~U[2026-12-05 11:59:59.900Z]

    ws_state = %WSState{
      heartbeat_interval: @heartbeat_interval,
      last_heartbeat_send: sent_at,
      last_heartbeat_ack: now
    }

    sessions = [{:connected, ws_state}]

    assert GatewayHealth.connected?(sessions, GatewayHealth.connections(sessions), now)
  end

  # Nostrum has none while its shard supervisor restarts them.
  test "does not count the bot as connected when it has no shard session" do
    now = ~U[2026-12-05 12:00:00.000Z]

    refute GatewayHealth.connected?([], %{}, now)
  end

  # The states a shard session goes through while it connects or reconnects:
  # it keeps its last acknowledgement from the previous connection.
  for state_name <- [:disconnected, :connecting_http, :connecting_ws] do
    test "does not count a session in the #{state_name} state as connected" do
      state_name = unquote(state_name)
      now = ~U[2026-12-05 12:00:00.000Z]
      ws_state = %WSState{heartbeat_interval: @heartbeat_interval, last_heartbeat_ack: now}

      sessions = [{state_name, ws_state}]

      refute GatewayHealth.connected?(sessions, GatewayHealth.connections(sessions), now)
    end
  end

  # Nostrum sends a heartbeat every interval and reconnects when the previous
  # one went unacknowledged, so a connected session's last heartbeat is at
  # most one interval old, two with a slow round trip. An older one means
  # the session is stuck, for example in a process that no longer runs its
  # heartbeat timer.
  for {age_label, send_age_ms, expected, verdict} <- [
        {"exactly two heartbeat intervals", 2 * @heartbeat_interval, true, "connected"},
        {"just over two heartbeat intervals", 2 * @heartbeat_interval + 1, false, "not connected"}
      ] do
    test "counts a connected session whose last acknowledged heartbeat was sent #{age_label} ago as #{verdict}" do
      send_age_ms = unquote(send_age_ms)
      expected = unquote(expected)
      now = ~U[2026-12-05 12:00:00.000Z]
      sent_at = DateTime.add(now, -send_age_ms, :millisecond)
      acknowledged_at = DateTime.add(sent_at, 100, :millisecond)

      ws_state = %WSState{
        heartbeat_interval: @heartbeat_interval,
        last_heartbeat_send: sent_at,
        last_heartbeat_ack: acknowledged_at
      }

      sessions = [{:connected, ws_state}]

      assert GatewayHealth.connected?(sessions, GatewayHealth.connections(sessions), now) ==
               expected
    end
  end

  # Nostrum enters the connected state on the websocket upgrade and counts
  # the upgrade as an acknowledgement. Discord's HELLO then gives the
  # interval, Nostrum identifies and sends its first heartbeat up to one
  # interval later. Until a heartbeat is sent, nothing shows that Discord
  # accepted the connection, which READY has not confirmed yet either. A
  # session before HELLO, with no heartbeat interval yet, is this case too:
  # Nostrum schedules no heartbeat before it knows the interval.
  test "does not count a connected session that has sent no heartbeat yet as connected" do
    now = ~U[2026-12-05 12:00:00.000Z]

    ws_state = %WSState{
      heartbeat_interval: @heartbeat_interval,
      last_heartbeat_ack: now,
      last_heartbeat_send: nil
    }

    sessions = [{:connected, ws_state}]

    refute GatewayHealth.connected?(sessions, GatewayHealth.connections(sessions), now)
  end

  # Nostrum reconnects on every close code, an invalid token's 4004
  # included, and each websocket upgrade counts as an acknowledgement. When
  # Discord closes the connection after IDENTIFY, before Nostrum's first
  # heartbeat on it, the last heartbeat sent is the one from the last
  # connection Discord accepted, and only ages.
  test "does not count a session looping on reconnects as connected" do
    now = ~U[2026-12-05 12:00:00.000Z]
    last_accepted_heartbeat_at = DateTime.add(now, -(2 * @heartbeat_interval + 1), :millisecond)

    ws_state = %WSState{
      heartbeat_interval: @heartbeat_interval,
      last_heartbeat_send: last_accepted_heartbeat_at,
      last_heartbeat_ack: now
    }

    sessions = [{:connected, ws_state}]

    refute GatewayHealth.connected?(sessions, GatewayHealth.connections(sessions), now)
  end

  # When a bot that was connected loses its token, Nostrum resumes at once,
  # Discord closes each connection with 4004 within a second, and the loop
  # starts again. A heartbeat Nostrum sends before one of those closes
  # stays recent, and the next upgrade counts as its acknowledgement. Every
  # reconnect opens a new gun connection, so a session counts only on the
  # connection the previous check saw it on, ten seconds earlier: a
  # connection that lives under a second never does.
  test "does not count a connected session whose connection changed since the previous check" do
    now = ~U[2026-12-05 12:00:00.000Z]
    shard_num = 0
    connection = :c.pid(0, 250, 0)
    previous_connection = :c.pid(0, 251, 0)
    sent_at = DateTime.add(now, -30_000, :millisecond)

    ws_state = %WSState{
      shard_num: shard_num,
      conn: connection,
      heartbeat_interval: @heartbeat_interval,
      last_heartbeat_send: sent_at,
      last_heartbeat_ack: now
    }

    previous_connections = %{shard_num => previous_connection}

    refute GatewayHealth.connected?([{:connected, ws_state}], previous_connections, now)
  end

  # The first check after the bot starts, or after Nostrum's shard
  # supervisor restarted the sessions, has nothing to compare with: the
  # connection has not lived a check interval yet as far as it can tell.
  test "does not count a connected session the previous check did not see" do
    now = ~U[2026-12-05 12:00:00.000Z]
    connection = :c.pid(0, 250, 0)
    sent_at = DateTime.add(now, -100, :millisecond)

    ws_state = %WSState{
      shard_num: 0,
      conn: connection,
      heartbeat_interval: @heartbeat_interval,
      last_heartbeat_send: sent_at,
      last_heartbeat_ack: now
    }

    refute GatewayHealth.connected?([{:connected, ws_state}], %{}, now)
  end

  # Between a heartbeat and its acknowledgement, one round trip to Discord,
  # nothing shows yet that Discord still answers, so the session counts as
  # not connected. A check rarely falls in that window, and when it does the
  # file is missing until the next check, 10 seconds later: one failed probe
  # at most, where Docker needs three in a row. Counting it as connected
  # would instead keep the file fresh for a minute on a session whose
  # heartbeat Discord never acknowledges.
  test "does not count a session waiting for its last heartbeat's acknowledgement as connected" do
    now = ~U[2026-12-05 12:00:00.000Z]
    sent_at = DateTime.add(now, -100, :millisecond)
    previous_ack_at = DateTime.add(sent_at, -@heartbeat_interval, :millisecond)

    ws_state = %WSState{
      heartbeat_interval: @heartbeat_interval,
      last_heartbeat_send: sent_at,
      last_heartbeat_ack: previous_ack_at
    }

    sessions = [{:connected, ws_state}]

    refute GatewayHealth.connected?(sessions, GatewayHealth.connections(sessions), now)
  end
end
