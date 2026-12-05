defmodule ServerWeb.DomainEventStreamControllerTest do
  use ServerWeb.ConnCase, async: true

  test "refuses a request without an API token with 401, before it starts streaming", %{
    conn: conn
  } do
    expected_status = 401
    expected_body = %{"errors" => %{"detail" => "Unauthorized"}}

    conn = get(conn, ~p"/api/domain-events")

    assert json_response(conn, expected_status) == expected_body
  end
end
