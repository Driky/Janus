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

  test "reports any other answer with its status and Discord's message" do
    token = "a-bot-token"
    body = ~s({"message": "You are being rate limited.", "retry_after": 1.5, "global": false})
    get = fn _url, _headers -> {:ok, 429, body} end
    expected = "Discord answered GET /users/@me with status 429: You are being rate limited."

    assert {:error, message} = DiscordApi.current_bot(get, token)
    assert message =~ expected
  end

  test "reports a request that never reached Discord as a network error" do
    token = "a-bot-token"
    get = fn _url, _headers -> {:error, :timeout} end
    expected = "Could not reach Discord for GET /users/@me: :timeout"

    assert {:error, message} = DiscordApi.current_bot(get, token)
    assert message =~ expected
  end

  # A captive portal or a misconfigured proxy can answer 200 with a page of
  # its own instead of Discord's JSON.
  test "reports a success answer that is not the JSON Discord sends" do
    token = "a-bot-token"
    body = "<html>Sign in to the hotel Wi-Fi</html>"
    get = fn _url, _headers -> {:ok, 200, body} end
    expected = "Discord's answer to GET /users/@me is not what Discord sends"

    assert {:error, message} = DiscordApi.current_bot(get, token)
    assert message =~ expected
  end

  test "reads the application id from the bot's application" do
    token = "a-bot-token"
    application_id = "1100000000000000007"
    application_url = "https://discord.com/api/v10/oauth2/applications/@me"
    body = ~s({"id": "#{application_id}", "name": "Janus", "bot_public": false})

    get = fn
      ^application_url, _headers -> {:ok, 200, body}
      _other_url, _headers -> {:ok, 404, ~s({"message": "404: Not Found", "code": 0})}
    end

    assert DiscordApi.current_application_id(get, token) == {:ok, application_id}
  end

  test "lists the guilds the bot is in by id and name" do
    token = "a-bot-token"
    guilds_url = "https://discord.com/api/v10/users/@me/guilds"

    body = ~s([
      {"id": "1100000000000000001", "name": "Janus test", "owner": true, "permissions": "0"},
      {"id": "1100000000000000002", "name": "Raid night", "owner": false, "permissions": "0"}
    ])

    expected_guilds = [
      %{id: "1100000000000000001", name: "Janus test"},
      %{id: "1100000000000000002", name: "Raid night"}
    ]

    get = fn
      ^guilds_url, _headers -> {:ok, 200, body}
      _other_url, _headers -> {:ok, 404, ~s({"message": "404: Not Found", "code": 0})}
    end

    assert DiscordApi.current_guilds(get, token) == {:ok, expected_guilds}
  end

  # View Channel, Send Messages, Embed Links, Manage Threads and Send
  # Messages in Threads, which the bot gives itself on the forum, plus
  # Manage Channels and Manage Roles to lock it, and Read Message History
  # to find the forum's closed posts.
  test "builds the link that adds the bot to a guild with the permissions it needs for the forum" do
    application_id = "1100000000000000007"

    expected_url =
      "https://discord.com/oauth2/authorize?client_id=1100000000000000007" <>
        "&scope=bot+applications.commands&permissions=292326296592&integration_type=0"

    assert DiscordApi.invite_url(application_id) == expected_url
  end
end
