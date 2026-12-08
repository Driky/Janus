defmodule Bot.Discord.PingIntegrationTest do
  # The whole bot side of /ping and of its Ping again button: the consumer,
  # the button router, the use case, the server port over the real
  # generated client and Req, against a local HTTP server that answers like
  # the server's /api/ping. Only Discord is mocked.
  #
  # Not async: it points the application environment at the real server
  # client and at the local server.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.PingButton
  alias Bot.Discord.Infrastructure.ServerClient
  alias Nostrum.Struct.ApplicationCommandInteractionData
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  # Every interaction in a guild reads the acting member's admin rights
  # there; the tests about something else find none.
  setup do
    stub_guild_without_admin_rights()
  end

  @existing_person_body ~s({"person_id":"01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f","created":false,"roles":[]})

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server, ServerClient)
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")

    on_exit(fn ->
      Application.put_env(:bot, :server, Bot.ServerMock)
      Application.delete_env(:bot, :server_base_url)
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    # Every interaction resolves the acting member's Person first; the tests
    # about the ping find one already registered.
    Bypass.stub(bypass, "POST", "/api/persons/discord", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, @existing_person_body)
    end)

    {:ok, bypass: bypass}
  end

  test "a /ping is answered with the server's pong, fetched through the client", %{
    bypass: bypass
  } do
    interaction = ping_interaction()
    ping_body = ~s({"message":"pong"})

    expected_edit = %{
      content: ~s(Up: the server answered "pong" to a ping.),
      components: PingButton.components()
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
      components: PingButton.components()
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
      components: PingButton.components()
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
  # The router catches whatever the handler raises, so the mocks report
  # their calls by message and a crashed handler fails the test.
  test "a Ping again click on an earlier reply pings the server and edits that reply", %{
    bypass: bypass
  } do
    custom_id = "ping"
    interaction = button_interaction(custom_id)
    ping_body = ~s({"message":"pong"})
    expected_response = %{type: 6}

    expected_edit = %{
      content: ~s(Up: the server answered "pong" to a ping.),
      components: PingButton.components()
    }

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, ping_body)
    end)

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
      send(test_pid, {:acknowledged, received, response})
      {:ok}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn received, edit ->
      send(test_pid, {:edited, received, edit})
      {:ok, %{}}
    end)

    capture_interaction_log(fn ->
      Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
    end)

    assert_received {:acknowledged, ^interaction, ^expected_response}
    assert_received {:edited, ^interaction, ^expected_edit}
  end

  test "a /ping first resolves the member's Person on the server, with the bot's API token, then pings",
       %{bypass: bypass} do
    interaction = ping_interaction()
    expected_authorization = ["Bearer " <> Application.fetch_env!(:bot, :server_api_token)]

    expected_body = %{
      "discord_user_id" => "80351110224678912",
      "display_name" => "Ada",
      "server" => %{"discord_server_id" => "1100000000000000001", "administrator" => false}
    }

    created_body =
      ~s({"person_id":"01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f","created":true,"roles":[]})

    ping_body = ~s({"message":"pong"})
    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      authorization = Plug.Conn.get_req_header(conn, "authorization")
      send(test_process, {:resolved, authorization, JSON.decode!(body)})

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(201, created_body)
    end)

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, :pinged)
      Plug.Conn.resp(conn, 200, ping_body)
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    capture_log(fn -> Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}}) end)

    assert [next_message(), next_message()] == [
             {:resolved, expected_authorization, expected_body},
             :pinged
           ]
  end

  # The oldest message in the test process's mailbox.
  defp next_message do
    receive do
      message -> message
    after
      0 -> :nothing
    end
  end

  defp ping_interaction do
    %Interaction{
      id: 1_300_000_000_000_000_001,
      application_id: 1_200_000_000_000_000_001,
      type: 2,
      token: "interaction-token",
      guild_id: 1_100_000_000_000_000_001,
      data: %ApplicationCommandInteractionData{name: "ping", type: 1},
      member: member(),
      user: %User{id: 80_351_110_224_678_912, username: "ada", global_name: "Ada"}
    }
  end
end
