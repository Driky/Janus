defmodule Bot.Discord.Infrastructure.GatewayHealthTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.GatewayHealth
  alias Nostrum.Struct.WSState

  # The heartbeat interval Discord's HELLO usually gives, in milliseconds.
  @heartbeat_interval 41_250

  test "counts a connected session whose last heartbeat was just acknowledged as connected" do
    now = ~U[2026-12-05 12:00:00.000Z]
    ws_state = %WSState{heartbeat_interval: @heartbeat_interval, last_heartbeat_ack: now}

    assert GatewayHealth.connected?([{:connected, ws_state}], now)
  end

  # Nostrum has none while its shard supervisor restarts them.
  test "does not count the bot as connected when it has no shard session" do
    now = ~U[2026-12-05 12:00:00.000Z]

    refute GatewayHealth.connected?([], now)
  end

  # The states a shard session goes through while it connects or reconnects:
  # it keeps its last acknowledgement from the previous connection.
  for state_name <- [:disconnected, :connecting_http, :connecting_ws] do
    test "does not count a session in the #{state_name} state as connected" do
      state_name = unquote(state_name)
      now = ~U[2026-12-05 12:00:00.000Z]
      ws_state = %WSState{heartbeat_interval: @heartbeat_interval, last_heartbeat_ack: now}

      refute GatewayHealth.connected?([{state_name, ws_state}], now)
    end
  end
end
