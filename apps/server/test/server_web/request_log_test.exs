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
end
