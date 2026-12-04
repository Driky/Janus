defmodule ServerWeb.HealthControllerTest do
  use ServerWeb.ConnCase, async: true

  test "GET /health reports ok when the database answers", %{conn: conn} do
    expected_status = 200
    expected_body = %{"status" => "ok"}

    conn = get(conn, ~p"/health")

    assert json_response(conn, expected_status) == expected_body
  end
end
