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

  test "asks API v10 for the current user as the bot, with the user agent Discord requires" do
    token = "a-bot-token"
    expected_url = "https://discord.com/api/v10/users/@me"
    expected_authorization = {"authorization", "Bot a-bot-token"}
    version = Mix.Project.config()[:version]

    expected_user_agent =
      {"user-agent", "DiscordBot (https://github.com/Driky/Janus, #{version})"}

    body = ~s({"id": "1100000000000000042", "username": "Janus"})

    get = fn url, headers ->
      send(self(), {:requested, url, headers})
      {:ok, 200, body}
    end

    DiscordApi.current_bot(get, token)

    assert_received {:requested, ^expected_url, headers}
    assert expected_authorization in headers
    assert expected_user_agent in headers
  end

  test "reports a token Discord rejects as invalid" do
    token = "not-a-bot-token"
    body = ~s({"message": "401: Unauthorized", "code": 0})
    get = fn _url, _headers -> {:ok, 401, body} end

    assert {:error, message} = DiscordApi.current_bot(get, token)
    assert message =~ "Discord rejected the bot token (401 Unauthorized)"
  end
end
