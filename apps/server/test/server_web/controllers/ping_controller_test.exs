defmodule ServerWeb.PingControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  test "GET /api/ping answers pong", %{conn: conn} do
    expected_status = 200
    expected_body = %{"message" => "pong"}

    conn = get(conn, ~p"/api/ping")

    assert json_response(conn, expected_status) == expected_body
  end

  test "GET /api/ping answers what the API spec describes", %{conn: conn} do
    operation_id = "ping"

    conn = get(conn, ~p"/api/ping")

    assert_operation_response(conn, operation_id)
  end
end
