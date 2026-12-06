defmodule ServerWeb.StreamCrashControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents.{ConsumerPositions, Outbox, Position}
  alias Server.DomainEventsFixture.WireEvent

  @error "** (RuntimeError) the stream could not get past it"

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "POST /api/domain-events/consumers/:consumer/crashes" do
    test "counts the crash and answers 200 with the count, as the API spec describes", %{
      conn: conn
    } do
      consumer = "bot"
      position = "742-18"
      expected_status = 200

      expected_body = %{
        "consumer" => consumer,
        "position" => position,
        "crashes" => 1,
        "parked" => false
      }

      conn = report_crash(conn, consumer, %{"position" => position, "error" => @error})

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "reportStreamCrash")
    end
  end

  defp report_crash(conn, consumer, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(~p"/api/domain-events/consumers/#{consumer}/crashes", Jason.encode!(body))
  end
end
