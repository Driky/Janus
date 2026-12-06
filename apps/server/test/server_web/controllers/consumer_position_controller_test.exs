defmodule ServerWeb.ConsumerPositionControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents.{ConsumerPositions, Position}

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "GET /api/domain-events/consumers/:consumer/position" do
    # Not 404: the bot reads a 404 as a server that serves no checkpoints,
    # never as "start from the beginning", which replays everything.
    test "answers 200 without a position for a consumer that saved none, as the API spec describes",
         %{conn: conn} do
      consumer = "bot"
      expected_status = 200
      expected_body = %{"consumer" => consumer}

      conn = get(conn, ~p"/api/domain-events/consumers/#{consumer}/position")

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "getConsumerPosition")
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/position" do
    test "saves the position and answers 200 with it, as the API spec describes", %{conn: conn} do
      consumer = "bot"
      position = "742-18"
      expected_status = 200
      expected_body = %{"consumer" => consumer, "position" => position}
      expected_checkpoint = {:ok, %Position{transaction_id: 742, sequence: 18}}

      conn = put_position(conn, consumer, %{"position" => position})

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "saveConsumerPosition")
      assert ConsumerPositions.fetch(consumer) == expected_checkpoint
    end
  end

  defp put_position(conn, consumer, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(~p"/api/domain-events/consumers/#{consumer}/position", Jason.encode!(body))
  end
end
