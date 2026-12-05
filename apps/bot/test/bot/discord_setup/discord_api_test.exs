defmodule Bot.DiscordSetup.DiscordApiTest do
  use ExUnit.Case, async: true

  alias Bot.DiscordSetup.DiscordApi

  test "returns the bot's username when Discord accepts the token" do
    token = "a-bot-token"
    username = "Janus"
    body = ~s({"id": "1100000000000000042", "username": "#{username}", "bot": true})
    get = fn _url, _headers -> {:ok, 200, body} end

    assert DiscordApi.current_bot(get, token) == {:ok, %{username: username}}
  end
end
