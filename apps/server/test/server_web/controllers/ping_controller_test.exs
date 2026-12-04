defmodule ServerWeb.PingControllerTest do
  use ServerWeb.ConnCase, async: true

  test "GET /api/ping answers pong", %{conn: conn} do
    expected_status = 200
    expected_body = %{"message" => "pong"}

    conn = get(conn, ~p"/api/ping")

    assert json_response(conn, expected_status) == expected_body
  end
end
