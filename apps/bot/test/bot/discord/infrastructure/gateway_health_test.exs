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

  # Nostrum starts its shards after the bot's own processes, and has none
  # while its shard supervisor restarts them.
  test "does not count the bot as connected when it has no shard session" do
    now = ~U[2026-12-05 12:00:00.000Z]

    refute GatewayHealth.connected?([], now)
  end
end
