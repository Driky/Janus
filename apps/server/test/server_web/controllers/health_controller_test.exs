defmodule ServerWeb.HealthControllerTest do
  use ServerWeb.ConnCase, async: true

  alias Server.Repo

  # Coolify's health check sends no API token: only the /api scope takes one.
  test "GET /health reports ok without an API token when the database answers", %{conn: conn} do
    expected_status = 200
    expected_body = %{"status" => "ok"}

    conn = get(conn, ~p"/health")

    assert json_response(conn, expected_status) == expected_body
  end

  # The endpoint parses neither the query nor the body any more: the router
  # does, for /api only, after the token check. A guard that /health, which
  # parses nothing, still answers a request that carries both.
  test "GET /health reports ok for a request with a query string and a JSON body", %{conn: conn} do
    json_body = ~s({"probe": true})
    expected_status = 200
    expected_body = %{"status" => "ok"}

    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> get("/health?source=probe", json_body)

    assert json_response(conn, expected_status) == expected_body
  end

  # Postgrex logs every failed connection attempt; the log is captured to keep
  # the test output clean.
  @tag :capture_log
  test "GET /health reports unavailable when the database cannot be reached", %{conn: conn} do
    # Nothing listens on port 1, so every connection attempt is refused.
    closed_port = 1
    expected_status = 503
    expected_body = %{"status" => "unavailable"}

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
         queue_target: 10,
         queue_interval: 10}
      )

    Repo.put_dynamic_repo(unreachable_repo)

    conn = get(conn, ~p"/health")

    assert json_response(conn, expected_status) == expected_body
  end
end
