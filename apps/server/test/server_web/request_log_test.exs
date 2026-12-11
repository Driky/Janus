defmodule ServerWeb.RequestLogTest do
  use ServerWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Server.Repo

  # Production logs at info, the level of the endpoint's request lines
  # ("GET /api/ping", "Sent 200 in ..."); the test environment logs only
  # warnings. A process level cannot let through what the primary level
  # drops, so these tests raise the primary level, which is global: the
  # module is not async, and ExUnit runs it once the async modules are done.
  setup do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  test "logs each API request at info", %{conn: conn} do
    expected_line = "GET /api/ping"

    conn = put_api_token(conn, :bot)

    log = capture_log([level: :info], fn -> get(conn, ~p"/api/ping") end)

    assert log =~ expected_line
  end

  for client <- [:bot, :web] do
    test "tags the request's log lines after the token check with the #{client}", %{conn: conn} do
      client = unquote(client)
      expected_tag = "api_client=#{client}"
      conn = put_api_token(conn, client)

      log = capture_log([level: :info], fn -> get(conn, ~p"/api/ping") end)

      assert log =~ expected_tag
    end
  end

  # The bot sends the interaction a request is made for as its ID, so the
  # server's lines of the request can be matched with the bot's.
  test "tags the request's log lines with the request ID the client sent", %{conn: conn} do
    request_id = "discord-interaction-1300000000000000004"
    expected_tag = "request_id=#{request_id}"

    conn =
      conn
      |> put_api_token(:bot)
      |> put_req_header("x-request-id", request_id)

    log = capture_log([level: :info], fn -> get(conn, ~p"/api/ping") end)

    assert log =~ expected_tag
  end

  # The name is what a member typed, on each keystroke of an autocomplete:
  # no line carries it, the request's parameters and the query's included,
  # even at debug, the level of both lines, which development logs at.
  test "logs no line holding the name findEventsByName is asked for, even at debug", %{conn: conn} do
    name = "secret plans"
    path = ~p"/api/persons/discord/80351110224678912/discord-servers/1100000000000000001/events"
    Logger.configure(level: :debug)

    conn = put_api_token(conn, :bot)

    log = capture_log([level: :debug], fn -> get(conn, path, name: name) end)

    assert {log =~ "GET " <> path, log =~ name} == {true, false}
  end

  # At info, not warning: the public host gets internet scanners, which would
  # bury real warnings, and a misconfigured client of our own already logs a
  # warning of its own.
  for {label, headers, expected_reason} <- [
        {"no header", [], "no Authorization header"},
        {"a malformed header", [{"authorization", "Basic unknown-api-token-0123456789abcdef"}],
         "a malformed Authorization header"},
        {"an unknown token", [{"authorization", "Bearer unknown-api-token-0123456789abcdef"}],
         "an unknown token"}
      ] do
    test "logs a refusal for #{label} once at info, with its reason", %{conn: conn} do
      headers = unquote(headers)
      expected_line = "[info] Refused an API request with #{unquote(expected_reason)}."
      conn = %{conn | req_headers: headers ++ conn.req_headers}

      log = capture_log([level: :info], fn -> get(conn, ~p"/api/ping") end)

      assert {String.contains?(log, expected_line), length(String.split(log, "Refused")) - 1} ==
               {true, 1}
    end
  end

  # Neither the token check nor Phoenix's own request lines (Plug.Telemetry
  # and Phoenix.Logger, which log the method, path, status, controller and
  # parameters, at debug included) print the request's headers.
  for {label, token} <- [
        {"a refused", "unknown-api-token-0123456789abcdef"},
        {"an accepted", Application.compile_env!(:janus_server, [:api_tokens, :bot])}
      ] do
    test "keeps the token of #{label} request out of the log", %{conn: conn} do
      token = unquote(token)
      conn = put_req_header(conn, "authorization", "Bearer " <> token)
      Logger.configure(level: :debug)

      log = capture_log([level: :debug], fn -> get(conn, ~p"/api/ping") end)

      refute log =~ token
    end
  end

  # Coolify's health check calls /health every few seconds, which would bury
  # the production log under its request lines. Both lines ("GET /health"
  # and "Sent 200 in ...") carry the request's id, so finding it nowhere in
  # the log rules out either one.
  test "does not log the health check's requests", %{conn: conn} do
    request_id_header = "x-request-id"

    {conn, log} = with_log([level: :info], fn -> get(conn, ~p"/health") end)

    [request_id] = get_resp_header(conn, request_id_header)
    refute log =~ request_id
  end

  # A failing health check is what explains Coolify restarting the server,
  # so its response line must stay in the log next to the restart. Postgrex
  # keeps logging refused connections until the repo stops, after the
  # capture below, so the whole test's log is captured too.
  @tag :capture_log
  test "logs a health check that answers unavailable", %{conn: conn} do
    # Nothing listens on port 1, so every connection attempt is refused.
    closed_port = 1
    fast_give_up_ms = 10
    expected_line = "Sent 503"

    # A second Repo instance outside the SQL sandbox, used only by this test
    # process. The short queue settings make checkouts give up within
    # milliseconds instead of the default second.
    unreachable_repo =
      start_supervised!(
        {Repo,
         name: nil,
         port: closed_port,
         pool: DBConnection.ConnectionPool,
         pool_size: 1,
         queue_target: fast_give_up_ms,
         queue_interval: fast_give_up_ms}
      )

    Repo.put_dynamic_repo(unreachable_repo)

    log = capture_log([level: :info], fn -> get(conn, ~p"/health") end)

    assert log =~ expected_line
  end
end
