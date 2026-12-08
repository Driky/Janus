defmodule Bot.Discord.Application.PingServerTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.PingServer

  setup :set_mox_private
  setup :verify_on_exit!

  test "replies with what the server answered" do
    server_message = "pong"
    expected_reply = ~s(Up: the server answered "pong" to a ping.)

    expect(Bot.ServerMock, :ping, fn -> {:ok, server_message} end)

    assert PingServer.run(Bot.ServerMock) == expected_reply
  end

  test "replies that the ping failed when the server cannot be reached" do
    failure_reason = :unreachable
    expected_reply = "Down: the ping to the server failed."

    expect(Bot.ServerMock, :ping, fn -> {:error, failure_reason} end)

    assert PingServer.run(Bot.ServerMock) == expected_reply
  end
end
