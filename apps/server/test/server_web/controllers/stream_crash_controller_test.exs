defmodule ServerWeb.StreamCrashControllerTest do
  # Not async: the API takes a client's own consumer only, so these tests
  # report the bot's crashes and save its checkpoint under the consumer
  # "bot", a key no test can make its own. An async test that wrote it too
  # would wait on this one's uncommitted row, or deadlock with it, and
  # ExUnit runs sync tests after async ones, one module at a time.
  use ServerWeb.ConnCase, async: false

  # Parking and refusing log errors and warnings, which the tests that
  # check them capture themselves.
  @moduletag :capture_log

  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents.{ConsumerPositions, Outbox, Position, StreamCrashRow}
  alias Server.DomainEventsFixture.WireEvent
  alias Server.Repo

  @error "** (RuntimeError) the stream could not get past it"

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "POST /api/domain-events/consumers/:consumer/crashes" do
    # Transaction 3, the first one Postgres hands out, so the position is
    # one this database has reached whatever ran before: the endpoint
    # refuses a transaction ID it has not handed out yet, which a fresh
    # database has not reached when this test runs early.
    test "counts the crash and answers 200 with the count, as the API spec describes", %{
      conn: conn
    } do
      consumer = "bot"
      position = "3-18"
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

  describe "POST /api/domain-events/consumers/:consumer/crashes, at the third crash in a row" do
    @tag :capture_log
    test "parks the stream message and answers 200 saying so, as the API spec describes", %{
      conn: conn
    } do
      consumer = "bot"

      {:ok, [published]} =
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([WireEvent.roster_changed()]))}
        end)

      position = Position.of(published)
      token = Position.to_string(position)
      body = %{"position" => token, "error" => @error}
      expected_status = 200

      expected_body = %{
        "consumer" => consumer,
        "position" => token,
        "crashes" => 3,
        "parked" => true
      }

      _first = report_crash(conn, consumer, body)
      _second = report_crash(conn, consumer, body)

      conn = report_crash(conn, consumer, body)

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "reportStreamCrash")
      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end
  end

  # The same rule as the checkpoint's: a client reports its own crashes only.
  describe "POST /api/domain-events/consumers/:consumer/crashes for a consumer that is not the requesting client" do
    for {label, client, consumer} <- [
          {"the web app reporting the bot's crash", :web, "bot"},
          {"the bot reporting under another name", :bot, "bots"}
        ] do
      test "answers the 403 the API spec describes to #{label}", %{conn: conn} do
        expected_status = 403
        expected_body = %{"errors" => %{"detail" => "Forbidden"}}

        conn =
          conn
          |> put_api_token(unquote(client))
          |> report_crash(unquote(consumer), %{"position" => "742-18", "error" => @error})

        assert json_response(conn, expected_status) == expected_body
        assert_operation_response(conn, "reportStreamCrash")
      end
    end
  end

  describe "POST /api/domain-events/consumers/:consumer/crashes with a position of another database" do
    test "answers the 400 the API spec describes, counting nothing", %{conn: conn} do
      consumer = "bot"
      foreign_position = "18446744073709551615-1"
      expected_status = 400

      expected_detail =
        "position 18446744073709551615-1 is a position of another database: its transaction " <>
          "ID is one this database has not handed out yet (was the database restored?), so " <>
          "read from the start of the stream"

      conn = report_crash(conn, consumer, %{"position" => foreign_position, "error" => @error})

      assert json_response(conn, expected_status) == %{"errors" => %{"detail" => expected_detail}}
      assert_operation_response(conn, "reportStreamCrash")
      assert Repo.get(StreamCrashRow, consumer) == nil
    end
  end

  describe "POST /api/domain-events/consumers/:consumer/crashes with a position it cannot read" do
    for {label, position} <- [
          {"letters", "latest"},
          {"a transaction ID past the largest transaction ID", "18446744073709551616-1"}
        ] do
      test "answers the 422 the API spec describes to #{label}, counting nothing", %{conn: conn} do
        consumer = "bot"
        expected_status = 422

        conn = report_crash(conn, consumer, %{"position" => unquote(position), "error" => @error})

        assert %{"errors" => %{"fields" => [%{"pointer" => "/position"}]}} =
                 json_response(conn, expected_status)

        assert_operation_response(conn, "reportStreamCrash")
        assert Repo.get(StreamCrashRow, consumer) == nil
      end
    end
  end

  # The server truncates nothing: a client sends a bounded error.
  describe "POST /api/domain-events/consumers/:consumer/crashes with an error out of bounds" do
    for {label, error} <- [
          {"an empty error", ""},
          {"an error longer than 8000 characters", String.duplicate("e", 8001)}
        ] do
      test "answers the 422 the API spec describes to #{label}, counting nothing", %{conn: conn} do
        consumer = "bot"
        expected_status = 422

        conn = report_crash(conn, consumer, %{"position" => "742-18", "error" => unquote(error)})

        assert %{"errors" => %{"fields" => [%{"pointer" => "/error"}]}} =
                 json_response(conn, expected_status)

        assert_operation_response(conn, "reportStreamCrash")
        assert Repo.get(StreamCrashRow, consumer) == nil
      end
    end
  end

  defp report_crash(conn, consumer, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(~p"/api/domain-events/consumers/#{consumer}/crashes", Jason.encode!(body))
  end
end
