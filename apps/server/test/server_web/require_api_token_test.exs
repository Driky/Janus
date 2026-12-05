defmodule ServerWeb.RequireApiTokenTest do
  use ServerWeb.ConnCase, async: true

  test "refuses an API request without a token with 401 and the error body", %{conn: conn} do
    expected_status = 401
    expected_body = %{"errors" => %{"detail" => "Unauthorized"}}

    conn = get(conn, ~p"/api/ping")

    assert json_response(conn, expected_status) == expected_body
  end
end
