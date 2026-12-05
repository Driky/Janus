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

  # `accepts` refuses a request that takes no JSON before the controller
  # runs, and Phoenix renders its 406 with ErrorJSON.
  test "GET /api/ping answers a request that takes no JSON with the 406 the API spec describes",
       %{conn: conn} do
    accept = "text/html"
    expected_status = 406
    spec = ServerWeb.ApiSpec.spec()

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("accept", accept)
        |> get(~p"/api/ping")
      end)

    response = spec.paths["/api/ping"].get.responses[expected_status]

    %OpenApiSpex.Reference{"$ref": "#/components/schemas/" <> schema_title} =
      response.content["application/json"].schema

    assert_schema(Jason.decode!(body), schema_title, spec)
  end
end
