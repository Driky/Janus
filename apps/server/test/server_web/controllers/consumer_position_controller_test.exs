defmodule ServerWeb.ConsumerPositionControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "GET /api/domain-events/consumers/:consumer/position" do
    # Not 404: the bot reads a 404 as a server that serves no checkpoints,
    # never as "start from the beginning", which replays everything.
    test "answers 200 with a null position for a consumer that saved none, as the API spec describes",
         %{conn: conn} do
      consumer = "bot"
      expected_status = 200
      expected_body = %{"consumer" => consumer, "position" => nil}

      conn = get(conn, ~p"/api/domain-events/consumers/#{consumer}/position")

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "getConsumerPosition")
    end
  end
end
