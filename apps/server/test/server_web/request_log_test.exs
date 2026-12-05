defmodule ServerWeb.RequestLogTest do
  use ServerWeb.ConnCase, async: false

  import ExUnit.CaptureLog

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

    log = capture_log([level: :info], fn -> get(conn, ~p"/api/ping") end)

    assert log =~ expected_line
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
end
