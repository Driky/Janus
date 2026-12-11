defmodule ServerWeb.ParkedStreamMessageControllerTest do
  use ServerWeb.ConnCase, async: true

  # Parking and refusing log errors and warnings, which the tests that
  # check them capture themselves.
  @moduletag :capture_log

  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents.{Outbox, ParkedStreamMessages, Position}
  alias Server.DomainEventsFixture.WireEvent
  alias Server.Repo

  @error "** (RuntimeError) the stream could not get past it"
  @janus_admin "ada"

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay" do
    test "closes a handled replay and answers 204, as the API spec describes", %{conn: conn} do
      consumer = "bot"
      position = replaying!(consumer)
      expected_status = 204

      conn =
        report_replay(conn, consumer, Position.to_string(position), %{
          "outcome" => "handled",
          "replay" => 1
        })

      assert response(conn, expected_status) == ""
      assert_operation_response(conn, "reportParkedStreamMessageReplay")

      assert [%{status: "replayed"}] =
               ParkedStreamMessages.list(consumer: consumer, include_closed: true)
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay of no replay" do
    test "answers the 404 the API spec describes when no parked stream message is replaying there",
         %{conn: conn} do
      consumer = "bot"
      position = "742-18"
      expected_status = 404

      conn = report_replay(conn, consumer, position, %{"outcome" => "handled", "replay" => 1})

      assert %{"errors" => %{"detail" => _detail}} = json_response(conn, expected_status)
      assert_operation_response(conn, "reportParkedStreamMessageReplay")
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay, failed without an error" do
    test "answers the 422 the API spec describes, leaving the replay replaying", %{conn: conn} do
      consumer = "bot"
      position = replaying!(consumer)
      expected_status = 422

      conn =
        report_replay(conn, consumer, Position.to_string(position), %{
          "outcome" => "failed",
          "replay" => 1
        })

      assert %{"errors" => %{"fields" => [%{"pointer" => "/error"}]}} =
               json_response(conn, expected_status)

      assert_operation_response(conn, "reportParkedStreamMessageReplay")
      assert [%{status: "replaying"}] = ParkedStreamMessages.list(consumer: consumer)
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay at a position it cannot read" do
    for {label, position} <- [
          {"letters", "latest"},
          {"a transaction ID past the largest transaction ID", "18446744073709551616-1"}
        ] do
      test "answers the 422 the API spec describes to #{label}", %{conn: conn} do
        consumer = "bot"
        expected_status = 422

        conn =
          report_replay(conn, consumer, unquote(position), %{
            "outcome" => "handled",
            "replay" => 1
          })

        assert %{"errors" => %{"fields" => [%{"pointer" => "/position"}]}} =
                 json_response(conn, expected_status)

        assert_operation_response(conn, "reportParkedStreamMessageReplay")
      end
    end
  end

  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay, failed" do
    @tag :capture_log
    test "opens a failed replay again with its error and answers 204", %{conn: conn} do
      consumer = "bot"
      position = replaying!(consumer)
      replay_error = "the replay is not a DomainEvent envelope: unknown_event_type"
      expected_status = 204

      conn =
        report_replay(conn, consumer, Position.to_string(position), %{
          "outcome" => "failed",
          "error" => replay_error,
          "replay" => 1
        })

      assert response(conn, expected_status) == ""
      assert_operation_response(conn, "reportParkedStreamMessageReplay")

      assert [%{status: "open", last_replay_error: ^replay_error}] =
               ParkedStreamMessages.list(consumer: consumer)
    end
  end

  # A Janus admin asked again while the first replay was in flight: the
  # first one's late outcome must not settle the second.
  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay of an earlier replay" do
    test "answers the 409 the API spec describes, leaving the newer replay replaying", %{
      conn: conn
    } do
      consumer = "bot"
      position = replaying!(consumer)
      earlier_replay = 1
      expected_status = 409
      {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)

      conn =
        report_replay(conn, consumer, Position.to_string(position), %{
          "outcome" => "failed",
          "error" => @error,
          "replay" => earlier_replay
        })

      assert %{"errors" => %{"detail" => _detail}} = json_response(conn, expected_status)
      assert_operation_response(conn, "reportParkedStreamMessageReplay")
      assert [%{status: "replaying", replays: 2}] = ParkedStreamMessages.list(consumer: consumer)
    end
  end

  # The same rule as the checkpoint's: a client reports its own replays only.
  describe "PUT /api/domain-events/consumers/:consumer/parked/:position/replay for a consumer that is not the requesting client" do
    test "answers the 403 the API spec describes to the web app reporting the bot's replay, recording nothing",
         %{conn: conn} do
      consumer = "bot"
      position = replaying!(consumer)
      expected_status = 403
      expected_body = %{"errors" => %{"detail" => "Forbidden"}}

      conn =
        conn
        |> put_api_token(:web)
        |> report_replay(consumer, Position.to_string(position), %{
          "outcome" => "handled",
          "replay" => 1
        })

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "reportParkedStreamMessageReplay")
      assert [%{status: "replaying"}] = ParkedStreamMessages.list(consumer: consumer)
    end
  end

  # Parks a stream message for the consumer, asks for its replay and
  # returns its position.
  defp replaying!(consumer) do
    {:ok, [published]} =
      Repo.transact(fn ->
        {:ok, Outbox.append(Server.DomainEventsFixture.versioned([WireEvent.roster_changed()]))}
      end)

    position = Position.of(published)
    _parked = ParkedStreamMessages.park(consumer, position, @error, 3)
    {:ok, _replaying} = ParkedStreamMessages.replay(consumer, position, @janus_admin)
    position
  end

  defp report_replay(conn, consumer, position, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(
      ~p"/api/domain-events/consumers/#{consumer}/parked/#{position}/replay",
      Jason.encode!(body)
    )
  end
end
