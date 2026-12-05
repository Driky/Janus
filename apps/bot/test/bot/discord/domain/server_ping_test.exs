defmodule Bot.Discord.Domain.ServerPingTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ServerPing

  test "the reply to an answered ping quotes what the server answered" do
    server_message = "pong"
    expected_reply = ~s(Up: the server answered "pong" to a ping.)

    assert ServerPing.reply({:answered, server_message}) == expected_reply
  end

  test "the reply to a failed ping says it failed, without the cause" do
    expected_reply = "Down: the ping to the server failed."

    assert ServerPing.reply(:failed) == expected_reply
  end
end
