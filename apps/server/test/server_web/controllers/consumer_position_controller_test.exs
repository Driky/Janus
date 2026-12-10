defmodule ServerWeb.ConsumerPositionControllerTest do
  # Not async: the API takes a client's own consumer only, so these tests
  # save the bot's checkpoint under the consumer "bot", a key no test can
  # make its own. An async test that wrote it too
  # would wait on this one's uncommitted row, or deadlock with it, and
  # ExUnit runs sync tests after async ones, one module at a time.
  use ServerWeb.ConnCase, async: false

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

  describe "GET /api/domain-events/consumers/:consumer/position, once saved" do
    test "answers 200 with the position the consumer saved, as the stream writes it", %{
      conn: conn
    } do
      consumer = "bot"
      expected_status = 200
      expected_body = %{"consumer" => consumer, "position" => "742-18"}
      :ok = ConsumerPositions.save(consumer, %Position{transaction_id: 742, sequence: 18})

      conn = get(conn, ~p"/api/domain-events/consumers/#{consumer}/position")

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "getConsumerPosition")
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/position" do
    # Transaction 3, the first one Postgres hands out, so the position is
    # one this database has reached whatever ran before: the endpoint
    # refuses a transaction ID it has not handed out yet, which a fresh
    # database has not reached when this test runs early.
    test "saves the position and answers 200 with it, as the API spec describes", %{conn: conn} do
      consumer = "bot"
      position = "3-18"
      expected_status = 200
      expected_body = %{"consumer" => consumer, "position" => position}
      expected_checkpoint = {:ok, %Position{transaction_id: 3, sequence: 18}}

      conn = put_position(conn, consumer, %{"position" => position})

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "saveConsumerPosition")
      assert ConsumerPositions.fetch(consumer) == expected_checkpoint
    end
  end

  describe "DELETE /api/domain-events/consumers/:consumer/position" do
    # The bot clears its checkpoint once the stream refused its position
    # with 400, so a restart does not load the refused position again.
    test "clears the consumer's checkpoint and answers 204, as the API spec describes", %{
      conn: conn
    } do
      consumer = "bot"
      expected_status = 204
      :ok = ConsumerPositions.save(consumer, %Position{transaction_id: 742, sequence: 18})

      conn = delete(conn, ~p"/api/domain-events/consumers/#{consumer}/position")

      assert response(conn, expected_status) == ""
      assert_operation_response(conn, "resetConsumerPosition")
      assert ConsumerPositions.fetch(consumer) == :none
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/position with a position of another database" do
    # A bot that kept a position across a restore into a new Postgres
    # cluster holds one this database has not reached: saved, it would be
    # served nothing for possibly millions of transactions once loaded.
    test "answers the 400 the API spec describes, saving nothing", %{conn: conn} do
      consumer = "bot"
      foreign_position = "18446744073709551615-1"
      expected_status = 400

      expected_detail =
        "position 18446744073709551615-1 is a position of another database: its transaction " <>
          "ID is one this database has not handed out yet (was the database restored?), so " <>
          "read from the start of the stream"

      conn = put_position(conn, consumer, %{"position" => foreign_position})

      assert json_response(conn, expected_status) == %{"errors" => %{"detail" => expected_detail}}
      assert_operation_response(conn, "saveConsumerPosition")
      assert ConsumerPositions.fetch(consumer) == :none
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/position with a position it cannot read" do
    for {label, position} <- [
          {"letters", "latest"},
          {"a third part", "1-2-3"},
          {"nothing", ""},
          {"a transaction ID past the largest transaction ID", "18446744073709551616-1"}
        ] do
      test "answers the 422 the API spec describes to #{label}, saving nothing", %{conn: conn} do
        consumer = "bot"
        expected_status = 422

        expected_fields = [
          %{
            "pointer" => "/position",
            "message" =>
              "a position is one position the stream sent, <transaction>-<sequence> " <>
                "(a transaction ID of at most 18446744073709551615 and a sequence of at most " <>
                "9223372036854775807, in decimal digits), or a bare sequence of at most " <>
                "9223372036854775807 that an earlier server sent"
          }
        ]

        conn = put_position(conn, consumer, %{"position" => unquote(position)})

        assert %{"errors" => %{"fields" => ^expected_fields}} =
                 json_response(conn, expected_status)

        assert_operation_response(conn, "saveConsumerPosition")
        assert ConsumerPositions.fetch(consumer) == :none
      end
    end
  end

  # The known consumers are exactly the API clients, each moving only its
  # own checkpoint: a typo cannot create a stale consumer that holds back
  # retention, and the web app's token cannot move the bot's.
  describe "a consumer that is not the requesting client" do
    for {label, client, consumer, method, operation_id} <- [
          {"the web app reading the bot's checkpoint", :web, "bot", :get, "getConsumerPosition"},
          {"the web app saving the bot's checkpoint", :web, "bot", :put, "saveConsumerPosition"},
          {"the bot saving under another name", :bot, "bots", :put, "saveConsumerPosition"},
          {"the web app clearing the bot's checkpoint", :web, "bot", :delete,
           "resetConsumerPosition"}
        ] do
      test "answers the 403 the API spec describes to #{label}, saving nothing", %{conn: conn} do
        consumer = unquote(consumer)
        expected_status = 403
        expected_body = %{"errors" => %{"detail" => "Forbidden"}}

        conn =
          conn
          |> put_api_token(unquote(client))
          |> request(unquote(method), consumer)

        assert json_response(conn, expected_status) == expected_body
        assert_operation_response(conn, unquote(operation_id))
        assert ConsumerPositions.fetch(consumer) == :none
      end
    end
  end

  defp request(conn, :get, consumer),
    do: get(conn, ~p"/api/domain-events/consumers/#{consumer}/position")

  defp request(conn, :delete, consumer),
    do: delete(conn, ~p"/api/domain-events/consumers/#{consumer}/position")

  defp request(conn, :put, consumer), do: put_position(conn, consumer, %{"position" => "742-18"})

  defp put_position(conn, consumer, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(~p"/api/domain-events/consumers/#{consumer}/position", Jason.encode!(body))
  end
end
