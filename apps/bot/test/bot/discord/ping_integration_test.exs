defmodule Bot.Discord.PingIntegrationTest do
  # The whole bot side of /ping and of its Ping again button: the consumer,
  # the button router, the use case, the server port over the real
  # generated client and Req, against a local HTTP server that answers like
  # the server's /api/ping. Only Discord is mocked.
  #
  # Not async: it points the application environment at the real server
  # client and at the local server.
  use ExUnit.Case, async: false

  import Mox

  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.ServerClient
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.WSState

  setup :verify_on_exit!

  # The Ping again button every /ping reply carries: one action row (type 1)
  # holding one secondary (style 2) button (type 2).
  @ping_again_components [
    %{
      type: 1,
      components: [%{type: 2, style: 2, label: "Ping again", custom_id: "ping"}]
    }
  ]

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server, ServerClient)
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")

    on_exit(fn ->
      Application.put_env(:bot, :server, Bot.ServerMock)
      Application.delete_env(:bot, :server_base_url)
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    {:ok, bypass: bypass}
  end

  test "a /ping is answered with the server's pong, fetched through the client", %{
    bypass: bypass
  } do
    interaction = ping_interaction()
    ping_body = ~s({"message":"pong"})

    expected_edit = %{
      content: ~s(Up: the server answered "pong" to a ping.),
      components: @ping_again_components
    }

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, ping_body)
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
  end

  @tag :capture_log
  test "a /ping is answered with the failure reply when the server errors", %{bypass: bypass} do
    interaction = ping_interaction()

    expected_edit = %{
      content: "Down: the ping to the server failed.",
      components: @ping_again_components
    }

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      Plug.Conn.resp(conn, 503, "")
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
  end

  # Members get no new wording: the log says the token was rejected.
  @tag :capture_log
  test "a /ping is answered with the failure reply when the server rejects the bot's token", %{
    bypass: bypass
  } do
    interaction = ping_interaction()
    unauthorized_status = 401
    unauthorized_body = ~s({"errors":{"detail":"Unauthorized"}})

    expected_edit = %{
      content: "Down: the ping to the server failed.",
      components: @ping_again_components
    }

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(unauthorized_status, unauthorized_body)
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
  end

  test "a /ping reaches the server with the bot's API token", %{bypass: bypass} do
    interaction = ping_interaction()
    expected_authorization = ["Bearer " <> Application.fetch_env!(:bot, :server_api_token)]
    ping_body = ~s({"message":"pong"})
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})

    assert_received {:authorization, ^expected_authorization}
  end

  # The after-restart case: the click is built from nothing but the custom
  # ID the message carries, with no state left from the /ping that posted
  # the button, as when the bot restarted between the two. The custom ID
  # alone takes it through the consumer and the button router to the ping.
  test "a Ping again click on an earlier reply pings the server and edits that reply", %{
    bypass: bypass
  } do
    custom_id = "ping"
    interaction = button_interaction(custom_id)
    ping_body = ~s({"message":"pong"})
    expected_response = %{type: 6}

    expected_edit = %{
      content: ~s(Up: the server answered "pong" to a ping.),
      components: @ping_again_components
    }

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, ping_body)
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn
      ^interaction, ^expected_response -> {:ok}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn
      ^interaction, ^expected_edit -> {:ok, %{}}
    end)

    Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
  end

  # A click on a button, as the gateway delivers it: a message component
  # interaction (type 3) on a button (component type 2) whose data holds
  # the button's custom ID.
  defp button_interaction(custom_id) do
    %Interaction{
      id: 1_300_000_000_000_000_002,
      application_id: 1_200_000_000_000_000_001,
      type: 3,
      token: "button-interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{custom_id: custom_id, component_type: 2}
    }
  end

  defp ping_interaction do
    %Interaction{
      id: 1_300_000_000_000_000_001,
      application_id: 1_200_000_000_000_000_001,
      type: 2,
      token: "interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{name: "ping", type: 1}
    }
  end
end
