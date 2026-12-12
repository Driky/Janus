defmodule Bot.Discord.Infrastructure.ServerClientTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ServerClient

  # The server's answer for a member whose Person exists, who holds no role.
  @existing_person_body ~s({"person_id":"01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f","created":false,"roles":[]})

  @checkpoint_path "/api/domain-events/consumers/bot/position"
  @crashes_path "/api/domain-events/consumers/bot/crashes"
  @parked_path "/api/domain-events/consumers/bot/parked"

  # The bodies the local server answers with in the failure cases below.
  @ping_body ~s({"message":"pong"})
  @error_body ~s({"errors":{}})
  @html_body "<html>pong</html>"
  @wrong_message_body ~s({"message":"ping"})
  @unauthorized_body ~s({"errors":{"detail":"Unauthorized"}})

  # The time budget of a request the local server answers: long enough for
  # it to answer even on a loaded machine, so only a server that never
  # answers reaches a timeout. It costs nothing while the server answers.
  @answer_timeout_ms 30_000
  # The time budget of a request the local server never answers: short, to
  # keep the test fast. Nothing else can happen before it runs out.
  @no_answer_timeout_ms 200

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  test "returns the message the server answered to the ping", %{bypass: bypass} do
    expected_message = "pong"

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, @ping_body)
    end)

    assert ServerClient.ping() == {:ok, expected_message}
  end

  @tag :capture_log
  # The server logs the request under that ID, so its lines can be matched
  # with the interaction's.
  test "names the interaction it is called for in the request's ID", %{bypass: bypass} do
    expected_request_id = ["discord-interaction-1300000000000000004"]
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:request_id, Plug.Conn.get_req_header(conn, "x-request-id")})

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, @ping_body)
    end)

    Logger.metadata(interaction_id: 1_300_000_000_000_000_004)
    ServerClient.ping()

    assert_received {:request_id, ^expected_request_id}
  end

  # A call made for no interaction, such as a domain event handler's,
  # leaves the server to give the request an ID of its own.
  test "sends no request ID when it is called for no interaction", %{bypass: bypass} do
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      send(test_process, {:request_id, Plug.Conn.get_req_header(conn, "x-request-id")})

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(200, @ping_body)
    end)

    Logger.metadata(interaction_id: nil)
    ServerClient.ping()

    assert_received {:request_id, []}
  end

  test "reports a ping that fails as an error with the client's reason", %{bypass: bypass} do
    expected_reason = :unreachable

    Bypass.down(bypass)

    assert ServerClient.ping() == {:error, expected_reason}
  end

  describe "logs why a ping failed" do
    for {server_behavior, label, expected_cause} <- [
          {:refuses_connections, "refuses the connection",
           "the server is unreachable (connection refused)"},
          {:answers_503, "answers with status 503", "it answered with status 503"},
          {:answers_html, "answers HTML",
           "its answer is not the PingResponse the API spec describes"},
          {:answers_ping, "answers ping instead of pong",
           "its answer is not the PingResponse the API spec describes"}
        ] do
      test "when the server #{label}", %{bypass: bypass, base_url: base_url} do
        expected_line =
          "[warning] Ping to the server at #{base_url} failed: #{unquote(expected_cause)}"

        arrange(unquote(server_behavior), bypass)

        log = capture_log(fn -> ServerClient.ping(@answer_timeout_ms) end)

        assert log =~ expected_line
      end
    end

    test "when the server does not answer in time", %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Ping to the server at #{base_url} failed: " <>
          "it did not answer within #{@no_answer_timeout_ms} ms"

      never_answer(bypass, "GET", "/api/ping")

      log = capture_log(fn -> ServerClient.ping(@no_answer_timeout_ms) end)

      assert log =~ expected_line
    end

    test "when the server rejects the bot's API token", %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Ping to the server at #{base_url} failed: the server rejected the bot's API token (401); check SERVER_API_TOKEN."

      arrange(:answers_401, bypass)

      log = capture_log(fn -> ServerClient.ping(@answer_timeout_ms) end)

      assert log =~ expected_line
    end

    # A guard, not the proof of the redaction: the log line of a refused ping
    # holds the server's 401 body, which never holds the token, so this
    # passes with or without the client's own redaction. It guards against
    # the 401 line ever logging the request that carried the token. The
    # client's test where Mint refuses the header proves the redaction.
    test "without the API token should the 401 line ever log the request", %{bypass: bypass} do
      api_token = Application.fetch_env!(:bot, :server_api_token)

      arrange(:answers_401, bypass)

      log = capture_log(fn -> ServerClient.ping(@answer_timeout_ms) end)

      refute log =~ api_token
    end

    # A guard, not the proof of the redaction: the crash report in the log
    # line may inspect the request that carries the token, but Req's inspect
    # already redacts the Authorization header today, so this passes with or
    # without the client's own redaction. It guards against Req changing
    # that. The client's test where Mint refuses the header proves the
    # redaction.
    test "without the API token should a crashed request's error ever hold it", %{
      bypass: bypass
    } do
      api_token = Application.fetch_env!(:bot, :server_api_token)

      arrange(:crashes, bypass)

      log = capture_log(fn -> ServerClient.ping(@answer_timeout_ms) end)

      refute log =~ api_token
    end

    # A proxy in front of the server may answer with a whole error page, on
    # every ping.
    test "with the body cut short when the server answers a large one", %{bypass: bypass} do
      large_body = String.duplicate("<p>Bad Gateway</p>", 5_000)
      max_log_bytes = 2_000

      answer(bypass, 200, large_body)

      log = capture_log(fn -> ServerClient.ping(@answer_timeout_ms) end)

      assert byte_size(log) < max_log_bytes
    end

    # The spec lists only 401 for the ping, which has a line of its own; once
    # it lists others, the server's error statuses come back as error
    # responses.
    test "when the server answers with an error status the spec lists", %{base_url: base_url} do
      status = Bot.ErrorResponseTransport.status()

      expected_line =
        "[warning] Ping to the server at #{base_url} failed: it answered with status #{status}"

      log =
        capture_log(fn ->
          ServerClient.ping(@answer_timeout_ms, client: Bot.ErrorResponseTransport)
        end)

      assert log =~ expected_line
    end

    # The runtime configuration refuses this port, but the test sets the
    # application environment directly, and Finch exits on it. It stands for
    # any request that crashes.
    test "when the request crashes" do
      base_url = "http://localhost:99999"
      expected_line = "[warning] Ping to the server at #{base_url} failed: the request crashed"

      Application.put_env(:bot, :server_base_url, base_url)

      log = capture_log(fn -> ServerClient.ping(@answer_timeout_ms) end)

      assert log =~ expected_line
    end

    test "when no server base URL is configured" do
      expected_line = "[warning] Ping to the server failed: no server base URL is configured"

      Application.delete_env(:bot, :server_base_url)

      log = capture_log(fn -> ServerClient.ping() end)

      assert log =~ expected_line
    end
  end

  describe "resolve_person" do
    for {status, created?} <- [{201, true}, {200, false}] do
      test "returns the Person the server answered with #{status}", %{bypass: bypass} do
        member = %DiscordMember{user_id: "80351110224678912", display_name: "Ada"}
        person_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
        status = unquote(status)
        created? = unquote(created?)
        body = JSON.encode!(%{"person_id" => person_id, "created" => created?, "roles" => []})
        expected = {:ok, %{person_id: person_id, created?: created?, roles: []}}

        Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.resp(status, body)
        end)

        assert ServerClient.resolve_person(member) == expected
      end
    end
  end

  describe "resolve_person returns the roles" do
    test "the server gives the member in the Discord server they act in", %{bypass: bypass} do
      member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        discord_server_admin?: true
      }

      person_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

      body =
        JSON.encode!(%{
          "person_id" => person_id,
          "created" => false,
          "roles" => ["discord_server_admin"]
        })

      expected = {:ok, %{person_id: person_id, created?: false, roles: [:discord_server_admin]}}

      Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, body)
      end)

      assert ServerClient.resolve_person(member) == expected
    end

    # The server ships a new role before the bot learns it, so a bot still
    # on the previous build gets a role it does not know.
    @tag :capture_log
    test "the bot knows, leaving out a role it does not know", %{bypass: bypass} do
      member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        discord_server_admin?: true
      }

      person_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
      unknown_role = "role_from_a_later_server"

      body =
        JSON.encode!(%{
          "person_id" => person_id,
          "created" => false,
          "roles" => ["discord_server_admin", unknown_role]
        })

      expected = {:ok, %{person_id: person_id, created?: false, roles: [:discord_server_admin]}}

      Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, body)
      end)

      assert ServerClient.resolve_person(member) == expected
    end
  end

  describe "resolve_person sends" do
    test "the Discord server the member acts in, with their admin rights there", %{
      bypass: bypass
    } do
      member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        discord_server_admin?: true
      }

      expected_server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, @existing_person_body)
      end)

      ServerClient.resolve_person(member)

      assert_received {:sent, %{"server" => ^expected_server}}
    end

    # The spec's server object is absent outside any server, never null.
    test "no Discord server for a member acting outside any server, as in a DM", %{
      bypass: bypass
    } do
      member = %DiscordMember{user_id: "80351110224678912", display_name: "Ada"}
      expected_body = %{"discord_user_id" => "80351110224678912", "display_name" => "Ada"}
      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, @existing_person_body)
      end)

      ServerClient.resolve_person(member)

      assert_received {:sent, ^expected_body}
    end
  end

  describe "resolve_person logs why it failed" do
    @validation_body ~s({"errors":{"detail":"Unprocessable Content","fields":[{"pointer":"/display_name","message":"a display name cannot be blank"}]}})

    for {label, server_behavior, expected_reason, expected_cause} <- [
          {"refuses the connection", :refuses_connections, :unreachable,
           "the server is unreachable (connection refused)"},
          {"rejects the bot's API token", :resolve_answers_401, {:error_response, 401},
           "the server rejected the bot's API token (401); check SERVER_API_TOKEN"},
          {"refuses the request with 422", :resolve_answers_422, {:error_response, 422},
           "it answered with status 422: "}
        ] do
      test "when the server #{label}", %{bypass: bypass, base_url: base_url} do
        member = %DiscordMember{user_id: "80351110224678912", display_name: "Ada"}
        expected_reason = unquote(Macro.escape(expected_reason))

        expected_line =
          "[warning] Resolving the Person of Discord user 80351110224678912 at #{base_url} failed: " <>
            unquote(expected_cause)

        arrange(unquote(server_behavior), bypass)

        {result, log} =
          with_log(fn -> ServerClient.resolve_person(member, @answer_timeout_ms) end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    test "when the server does not answer in time", %{bypass: bypass, base_url: base_url} do
      member = %DiscordMember{user_id: "80351110224678912", display_name: "Ada"}
      expected_reason = :timeout

      expected_line =
        "[warning] Resolving the Person of Discord user 80351110224678912 at #{base_url} failed: " <>
          "it did not answer within #{@no_answer_timeout_ms} ms"

      never_answer(bypass, "POST", "/api/persons/discord")

      {result, log} =
        with_log(fn -> ServerClient.resolve_person(member, @no_answer_timeout_ms) end)

      assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
    end
  end

  describe "load_stream_checkpoint" do
    test "returns the position the server holds for the consumer", %{
      bypass: bypass,
      base_url: base_url
    } do
      position = "742-18"
      answer_checkpoint(bypass, 200, ~s({"consumer":"bot","position":"#{position}"}))

      assert ServerClient.load_stream_checkpoint("bot", stream_connection(base_url)) ==
               {:ok, position}
    end
  end

  describe "load_stream_checkpoint logs why it failed" do
    for {status, body, label, expected_cause} <- [
          {503, @error_body, "answers with status 503", "it answered with status 503"},
          {401, @unauthorized_body, "rejects the bot's API token",
           "the server rejected the bot's API token (401); check SERVER_API_TOKEN"},
          {404, @error_body, "serves no checkpoints",
           "it answered with status 404: the server serves no stream checkpoints, so it is " <>
             "older than the bot, or SERVER_BASE_URL is not the Janus server"},
          {200, ~s({"consumer":"bot","position":5}), "answers a position that is no token",
           "its answer is not the ConsumerPositionResponse the API spec describes"}
        ] do
      test "when the server #{label}", %{bypass: bypass, base_url: base_url} do
        expected_line =
          "[warning] Loading the domain event stream's checkpoint of consumer bot at " <>
            "#{base_url} failed: #{unquote(expected_cause)}"

        answer_checkpoint(bypass, unquote(status), unquote(body))

        log =
          capture_log(fn ->
            assert {:error, _reason} =
                     ServerClient.load_stream_checkpoint("bot", stream_connection(base_url))
          end)

        assert log =~ expected_line
      end
    end
  end

  describe "save_stream_checkpoint" do
    test "saves the position with a PUT to the consumer's checkpoint", %{
      bypass: bypass,
      base_url: base_url
    } do
      position = "742-18"
      expected_body = %{"position" => position}
      test_process = self()

      Bypass.expect_once(bypass, "PUT", @checkpoint_path, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:saved, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, ~s({"consumer":"bot","position":"#{position}"}))
      end)

      assert ServerClient.save_stream_checkpoint("bot", position, stream_connection(base_url)) ==
               :ok

      assert_received {:saved, ^expected_body}
    end
  end

  describe "save_stream_checkpoint logs why it failed" do
    # A refused save (a 4xx other than 408 and 429, whether the operation
    # lists it or not) is not tried again, and the checkpoint stays behind
    # until something is fixed, which is why it is an error. The server
    # away, or asking to try later, is a warning: the stream saves again.
    for {status, label, expected_line} <- [
          {503, "answers with status 503",
           "[warning] Saving the domain event stream's checkpoint of consumer bot (position " <>
             "742-18) at <base url> failed: it answered with status 503"},
          {429, "limits the rate with 429",
           "[warning] Saving the domain event stream's checkpoint of consumer bot (position " <>
             "742-18) at <base url> failed: it answered with status 429"},
          {400, "refuses the position",
           "[error] Saving the domain event stream's checkpoint of consumer bot (position " <>
             "742-18) at <base url> failed: it answered with status 400"},
          {403, "refuses the consumer with 403",
           "[error] Saving the domain event stream's checkpoint of consumer bot (position " <>
             "742-18) at <base url> failed: it answered with status 403"},
          {404, "serves no checkpoints",
           "[error] Saving the domain event stream's checkpoint of consumer bot (position " <>
             "742-18) at <base url> failed: it answered with status 404: the server serves no " <>
             "stream checkpoints, so it is older than the bot, or SERVER_BASE_URL is not the " <>
             "Janus server"}
        ] do
      test "when the server #{label}", %{bypass: bypass, base_url: base_url} do
        position = "742-18"
        expected_line = String.replace(unquote(expected_line), "<base url>", base_url)

        Bypass.expect_once(bypass, "PUT", @checkpoint_path, fn conn ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.resp(unquote(status), @error_body)
        end)

        log =
          capture_log(fn ->
            assert {:error, _reason} =
                     ServerClient.save_stream_checkpoint(
                       "bot",
                       position,
                       stream_connection(base_url)
                     )
          end)

        assert log =~ expected_line
      end
    end
  end

  describe "report_stream_crash" do
    test "reports the crash with a POST to the consumer's crashes and returns what the server counted",
         %{bypass: bypass, base_url: base_url} do
      position = "742-18"
      error = "** (RuntimeError)\n    (bot) lib/stream.ex:1: f/1"
      expected_body = %{"position" => position, "error" => error}
      test_process = self()

      Bypass.expect_once(bypass, "POST", @crashes_path, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:reported, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(
          200,
          ~s({"consumer":"bot","position":"#{position}","crashes":3,"parked":true})
        )
      end)

      assert ServerClient.report_stream_crash("bot", position, error, stream_connection(base_url)) ==
               {:ok, %{crashes: 3, parked: true}}

      assert_received {:reported, ^expected_body}
    end

    # The server refuses an error past 8,000 characters, which it counts as
    # graphemes, so a crash that long would never be counted nor parked.
    test "cuts an error past 8,000 characters short, keeping its start and marking the cut",
         %{bypass: bypass, base_url: base_url} do
      position = "742-18"
      max_length = 8_000
      cut_mark = "[cut]"
      error_start = "** (RuntimeError) é"
      error = error_start <> String.duplicate("é", max_length)
      test_process = self()

      Bypass.expect_once(bypass, "POST", @crashes_path, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:reported, JSON.decode!(body)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(
          200,
          ~s({"consumer":"bot","position":"#{position}","crashes":1,"parked":false})
        )
      end)

      {:ok, _crash_report} =
        ServerClient.report_stream_crash("bot", position, error, stream_connection(base_url))

      assert_received {:reported, %{"error" => sent_error}}
      assert String.length(sent_error) == max_length
      assert String.starts_with?(sent_error, error_start)
      assert String.ends_with?(sent_error, cut_mark)
    end
  end

  describe "report_stream_crash logs why it failed" do
    # A server older than the bot has no crash reports: it cannot park, so
    # the crash goes on as before, and the log says why.
    for {status, label, expected_line} <- [
          {503, "answers with status 503",
           "[error] Reporting the crash of the domain event stream of consumer bot at position " <>
             "742-18 at <base url> failed: it answered with status 503"},
          {404, "parks no stream messages",
           "[error] Reporting the crash of the domain event stream of consumer bot at position " <>
             "742-18 at <base url> failed: it answered with status 404: the server parks no " <>
             "stream messages, so it is older than the bot, or SERVER_BASE_URL is not the " <>
             "Janus server"}
        ] do
      test "when the server #{label}", %{bypass: bypass, base_url: base_url} do
        expected_line = String.replace(unquote(expected_line), "<base url>", base_url)

        Bypass.expect_once(bypass, "POST", @crashes_path, fn conn ->
          conn
          |> Plug.Conn.put_resp_content_type("application/json")
          |> Plug.Conn.resp(unquote(status), @error_body)
        end)

        log =
          capture_log(fn ->
            assert {:error, _reason} =
                     ServerClient.report_stream_crash(
                       "bot",
                       "742-18",
                       "** (RuntimeError)",
                       stream_connection(base_url)
                     )
          end)

        assert log =~ expected_line
      end
    end
  end

  describe "report_replay" do
    for {label, outcome, expected_body} <- [
          {"handled", :handled, %{"outcome" => "handled", "replay" => 2}},
          {"failed", {:failed, "it is not a DomainEvent envelope"},
           %{"outcome" => "failed", "replay" => 2, "error" => "it is not a DomainEvent envelope"}}
        ] do
      test "reports a #{label} replay with a PUT to the parked stream message's replay", %{
        bypass: bypass,
        base_url: base_url
      } do
        position = "742-18"
        replay = 2
        expected_body = unquote(Macro.escape(expected_body))
        test_process = self()

        Bypass.expect_once(bypass, "PUT", "#{@parked_path}/#{position}/replay", fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_process, {:reported, JSON.decode!(body)})
          Plug.Conn.resp(conn, 204, "")
        end)

        assert ServerClient.report_replay(
                 "bot",
                 position,
                 replay,
                 unquote(Macro.escape(outcome)),
                 stream_connection(base_url)
               ) == :ok

        assert_received {:reported, ^expected_body}
      end
    end
  end

  describe "report_replay with a long error" do
    # The server refuses a failed replay's error past 8,000 characters, so
    # the record would stay replaying with no outcome.
    test "cuts a failed replay's error past 8,000 characters short, keeping its start and marking the cut",
         %{bypass: bypass, base_url: base_url} do
      position = "742-18"
      max_length = 8_000
      cut_mark = "[cut]"
      error_start = "** (RuntimeError) é"
      error = error_start <> String.duplicate("é", max_length)
      test_process = self()

      Bypass.expect_once(bypass, "PUT", "#{@parked_path}/#{position}/replay", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:reported, JSON.decode!(body)})
        Plug.Conn.resp(conn, 204, "")
      end)

      :ok =
        ServerClient.report_replay(
          "bot",
          position,
          1,
          {:failed, error},
          stream_connection(base_url)
        )

      assert_received {:reported, %{"error" => sent_error}}
      assert String.length(sent_error) == max_length
      assert String.starts_with?(sent_error, error_start)
      assert String.ends_with?(sent_error, cut_mark)
    end
  end

  describe "report_replay logs why it failed" do
    # A Janus admin dismissed the parked stream message meanwhile.
    test "when the server finds nothing replaying there", %{bypass: bypass, base_url: base_url} do
      position = "742-18"

      expected_line =
        "[error] Reporting the outcome of replay 1 of the parked stream message of consumer " <>
          "bot at position 742-18 at #{base_url} failed: it answered with status 404"

      Bypass.expect_once(bypass, "PUT", "#{@parked_path}/#{position}/replay", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(404, ~s({"errors":{"detail":"Not Found"}}))
      end)

      log =
        capture_log(fn ->
          assert {:error, _reason} =
                   ServerClient.report_replay(
                     "bot",
                     position,
                     1,
                     :handled,
                     stream_connection(base_url)
                   )
        end)

      assert log =~ expected_line
    end
  end

  describe "report_replay of an earlier replay" do
    # A Janus admin asked again while this replay was in flight: the server
    # refuses its outcome, which is routine, and nothing is tried again.
    test "logs at info, not as an error, that the server refused it as the outcome of an earlier replay",
         %{bypass: bypass, base_url: base_url} do
      position = "742-18"
      replay = 1

      expected_line =
        "[info] The server refused the outcome of replay 1 of the parked stream message of " <>
          "consumer bot at position 742-18: a Janus admin asked for it again since, so the " <>
          "newer replay's outcome settles it"

      Bypass.expect_once(bypass, "PUT", "#{@parked_path}/#{position}/replay", fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(409, ~s({"errors":{"detail":"Conflict"}}))
      end)

      log =
        capture_log([level: :info], fn ->
          assert {:error, _reason} =
                   ServerClient.report_replay(
                     "bot",
                     position,
                     replay,
                     :handled,
                     stream_connection(base_url)
                   )
        end)

      assert log =~ expected_line
      refute log =~ "[error]"
    end
  end

  describe "reset_stream_checkpoint" do
    test "clears the consumer's checkpoint with a DELETE", %{bypass: bypass, base_url: base_url} do
      Bypass.expect_once(bypass, "DELETE", @checkpoint_path, &Plug.Conn.resp(&1, 204, ""))

      assert ServerClient.reset_stream_checkpoint("bot", stream_connection(base_url)) == :ok
    end

    test "logs why it failed", %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Clearing the domain event stream's checkpoint of consumer bot at " <>
          "#{base_url} failed: it answered with status 503"

      Bypass.expect_once(
        bypass,
        "DELETE",
        @checkpoint_path,
        &Plug.Conn.resp(&1, 503, @error_body)
      )

      log =
        capture_log(fn ->
          assert {:error, _reason} =
                   ServerClient.reset_stream_checkpoint("bot", stream_connection(base_url))
        end)

      assert log =~ expected_line
    end

    # A server rolled back past the checkpoints answers their path with
    # 404, as it does the load.
    test "logs a 404 as a server that serves no checkpoints", %{
      bypass: bypass,
      base_url: base_url
    } do
      expected_line =
        "[warning] Clearing the domain event stream's checkpoint of consumer bot at " <>
          "#{base_url} failed: it answered with status 404: the server serves no stream " <>
          "checkpoints, so it is older than the bot, or SERVER_BASE_URL is not the Janus server"

      Bypass.expect_once(
        bypass,
        "DELETE",
        @checkpoint_path,
        &Plug.Conn.resp(&1, 404, @error_body)
      )

      log =
        capture_log(fn ->
          assert {:error, _reason} =
                   ServerClient.reset_stream_checkpoint("bot", stream_connection(base_url))
        end)

      assert log =~ expected_line
    end
  end

  describe "set_forum_channel" do
    # The server saves the forum only for a Discord server admin of the Discord
    # server, so the request carries the member who picked it, as
    # resolve_person sends them.
    test "saves the forum channel with a PUT to the member's Discord server, sending the member",
         %{bypass: bypass} do
      guild_id = "1100000000000000001"
      forum_id = "1578694137836732426"

      member = %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: guild_id,
        discord_server_admin?: true
      }

      path = "/api/discord-servers/#{guild_id}/forum-channel"

      expected_request = %{
        "forum_channel_id" => forum_id,
        "discord_user_id" => "80351110224678912",
        "display_name" => "Ada",
        "server" => %{"discord_server_id" => guild_id, "administrator" => true}
      }

      body = JSON.encode!(%{"discord_server_id" => guild_id, "forum_channel_id" => forum_id})
      test_pid = self()

      Bypass.expect_once(bypass, "PUT", path, fn conn ->
        {:ok, request, conn} = Plug.Conn.read_body(conn)
        send(test_pid, {:request, JSON.decode!(request)})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.resp(200, body)
      end)

      result = ServerClient.set_forum_channel(member, forum_id)

      assert_received {:request, ^expected_request}
      assert result == :ok
    end
  end

  # The setup tells the member who ran it what to do from the coarse reason
  # alone: run it again when the server could not be reached, or ask whoever
  # runs the bot when the server refused the token or the request.
  describe "set_forum_channel gives a coarse reason and logs why it failed" do
    @forum_path "/api/discord-servers/1100000000000000001/forum-channel"
    @forum_member %DiscordMember{
      user_id: "80351110224678912",
      display_name: "Ada",
      server_id: "1100000000000000001",
      discord_server_admin?: true
    }
    @forbidden_body ~s({"errors":{"detail":"Forbidden"}})
    @forum_validation_body ~s({"errors":{"detail":"Unprocessable Content","fields":[{"pointer":"/forum_channel_id","message":"must be a snowflake"}]}})

    for {label, server_behavior, expected_reason, expected_cause} <- [
          {"refuses the connection", :refuses_connections, :unreachable,
           "the server is unreachable (connection refused)"},
          {"fails with 503", :forum_answers_503, :unreachable, "it answered with status 503"},
          {"limits the bot's rate with 429", :forum_answers_429, :unreachable,
           "it answered with status 429"},
          {"gives up waiting for the request with 408", :forum_answers_408, :unreachable,
           "it answered with status 408"},
          {"rejects the bot's API token", :forum_answers_401, :unauthorized,
           "the server rejected the bot's API token (401); check SERVER_API_TOKEN"},
          {"counts the member as no Discord server admin", :forum_answers_403,
           :not_discord_server_admin, "it answered with status 403: "},
          {"refuses the request with 422", :forum_answers_422, :rejected,
           "it answered with status 422: "}
        ] do
      test "when the server #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(Macro.escape(expected_reason))

        expected_line =
          "[warning] Saving forum channel 1578694137836732426 of Discord server " <>
            "1100000000000000001 at #{base_url} failed: " <> unquote(expected_cause)

        arrange(unquote(server_behavior), bypass)

        {result, log} =
          with_log(fn ->
            ServerClient.set_forum_channel(
              @forum_member,
              "1578694137836732426",
              @answer_timeout_ms
            )
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    test "when the server does not answer in time", %{bypass: bypass, base_url: base_url} do
      expected_reason = :unreachable

      expected_line =
        "[warning] Saving forum channel 1578694137836732426 of Discord server " <>
          "1100000000000000001 at #{base_url} failed: " <>
          "it did not answer within #{@no_answer_timeout_ms} ms"

      never_answer(bypass, "PUT", @forum_path)

      {result, log} =
        with_log(fn ->
          ServerClient.set_forum_channel(
            @forum_member,
            "1578694137836732426",
            @no_answer_timeout_ms
          )
        end)

      assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
    end
  end

  # The domain event stream passes its own base URL and API token; the
  # local server answers, so the calls get the answer timeout.
  defp stream_connection(base_url),
    do: [
      base_url: base_url,
      api_token: "test-bot-api-token-0123456789abcdef",
      timeout: @answer_timeout_ms
    ]

  defp answer_checkpoint(bypass, status, body) do
    Bypass.expect_once(bypass, "GET", @checkpoint_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(status, body)
    end)
  end

  defp arrange(:refuses_connections, bypass), do: Bypass.down(bypass)
  # The runtime configuration refuses this port, and Finch exits on it.
  defp arrange(:crashes, _bypass),
    do: Application.put_env(:bot, :server_base_url, "http://localhost:99999")

  defp arrange(:answers_401, bypass), do: answer(bypass, 401, @unauthorized_body)
  defp arrange(:answers_503, bypass), do: answer(bypass, 503, @error_body)
  defp arrange(:answers_html, bypass), do: answer(bypass, 200, @html_body)
  defp arrange(:answers_ping, bypass), do: answer(bypass, 200, @wrong_message_body)

  defp arrange(:resolve_answers_401, bypass),
    do: answer_resolve(bypass, 401, @unauthorized_body)

  defp arrange(:resolve_answers_422, bypass),
    do: answer_resolve(bypass, 422, @validation_body)

  defp arrange(:forum_answers_422, bypass) do
    Bypass.expect_once(bypass, "PUT", @forum_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(422, @forum_validation_body)
    end)
  end

  defp arrange(:forum_answers_503, bypass) do
    Bypass.expect_once(bypass, "PUT", @forum_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(503, @error_body)
    end)
  end

  defp arrange(:forum_answers_429, bypass) do
    Bypass.expect_once(bypass, "PUT", @forum_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(429, @error_body)
    end)
  end

  defp arrange(:forum_answers_408, bypass) do
    Bypass.expect_once(bypass, "PUT", @forum_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(408, @error_body)
    end)
  end

  defp arrange(:forum_answers_403, bypass) do
    Bypass.expect_once(bypass, "PUT", @forum_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(403, @forbidden_body)
    end)
  end

  defp arrange(:forum_answers_401, bypass) do
    Bypass.expect_once(bypass, "PUT", @forum_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(401, @unauthorized_body)
    end)
  end

  # The server never answers: the handler waits until the test is over. The
  # client gives up and closes the connection while the handler waits, so
  # Cowboy shuts the handler down, which Bypass would report as a failure.
  defp never_answer(bypass, method, path) do
    test_pid = self()

    Bypass.pass(bypass)

    Bypass.stub(bypass, method, path, fn conn ->
      test_ref = Process.monitor(test_pid)

      receive do
        {:DOWN, ^test_ref, :process, ^test_pid, _reason} -> conn
      end
    end)
  end

  defp answer_resolve(bypass, status, body) do
    Bypass.expect_once(bypass, "POST", "/api/persons/discord", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(status, body)
    end)
  end

  defp answer(bypass, status, body) do
    Bypass.expect_once(bypass, "GET", "/api/ping", fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(status, body)
    end)
  end
end
