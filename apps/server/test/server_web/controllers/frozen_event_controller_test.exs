defmodule ServerWeb.FrozenEventControllerTest do
  # Not async: the API takes a client's own consumer only, so these tests
  # freeze the bot's Events and save its checkpoint under the consumer
  # "bot", a key no test can make its own (see StreamCrashControllerTest).
  use ServerWeb.ConnCase, async: false

  # Freezing logs a warning, which these tests do not check.
  @moduletag :capture_log

  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEvents,
    Outbox,
    ParkedStreamMessageRow,
    Position
  }

  alias Server.DomainEventsFixture.WireEvent
  alias Server.Repo

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "POST /api/domain-events/consumers/:consumer/frozen-events" do
    test "freezes the Event, holds back the stream message, saves the checkpoint and answers 200, as the API spec describes",
         %{conn: conn} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)
      token = Position.to_string(position)
      expected_status = 200

      conn =
        post_json(conn, ~p"/api/domain-events/consumers/#{consumer}/frozen-events", %{
          "position" => token,
          "event_id" => gathering_id,
          "error" => @error
        })

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: position.sequence)

      assert %{"consumer" => ^consumer, "event_id" => ^gathering_id, "position" => ^token} =
               json_response(conn, expected_status)

      assert_operation_response(conn, "freezeEvent")
      assert {held.reason, ConsumerPositions.fetch(consumer)} == {"held", {:ok, position}}
    end
  end

  describe "POST /api/domain-events/consumers/:consumer/held" do
    test "holds back a stream message of a frozen Event and answers held, as the API spec describes",
         %{conn: conn} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      {:ok, _frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      token = Position.to_string(record!(gathering_id))
      expected_status = 200

      expected_body = %{
        "consumer" => consumer,
        "event_id" => gathering_id,
        "position" => token,
        "outcome" => "held"
      }

      conn = hold(conn, consumer, token, gathering_id)

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "holdStreamMessage")
    end

    # It resumed since the consumer learnt it was frozen.
    test "changes nothing for an Event not frozen and answers not_frozen, as the API spec describes",
         %{conn: conn} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      token = Position.to_string(record!(gathering_id))
      expected_status = 200

      expected_body = %{
        "consumer" => consumer,
        "event_id" => gathering_id,
        "position" => token,
        "outcome" => "not_frozen"
      }

      conn = hold(conn, consumer, token, gathering_id)

      assert json_response(conn, expected_status) == expected_body
      assert_operation_response(conn, "holdStreamMessage")
    end
  end

  # The same rules as the checkpoint's and the crash report's: a client
  # holds back and freezes its own only, and a position of another
  # database is refused, as the stream would refuse it.
  for {operation, path, extra} <- [
        {"freezeEvent", "frozen-events", %{"error" => @error}},
        {"holdStreamMessage", "held", %{}}
      ] do
    describe "#{operation} refusals" do
      test "answers the 403 the API spec describes to the web app acting for the bot", %{
        conn: conn
      } do
        body =
          Map.merge(
            %{"position" => "742-18", "event_id" => Ecto.UUID.generate()},
            unquote(Macro.escape(extra))
          )

        expected_status = 403

        conn =
          conn
          |> put_api_token(:web)
          |> post_json("/api/domain-events/consumers/bot/#{unquote(path)}", body)

        assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
        assert_operation_response(conn, unquote(operation))
      end

      # A client that names the wrong Event would tie the stream message to
      # another Event's frozen record: the outbox row at the position says
      # which Event it is about.
      test "answers the 422 the API spec describes to an Event the stream message is not about, saving nothing",
           %{conn: conn} do
        consumer = "bot"
        token = Position.to_string(record!(Ecto.UUID.generate()))
        other_event_id = Ecto.UUID.generate()

        body =
          Map.merge(
            %{"position" => token, "event_id" => other_event_id},
            unquote(Macro.escape(extra))
          )

        expected_status = 422

        conn = post_json(conn, "/api/domain-events/consumers/#{consumer}/#{unquote(path)}", body)

        assert %{"errors" => %{"fields" => [%{"pointer" => "/event_id"}]}} =
                 json_response(conn, expected_status)

        assert_operation_response(conn, unquote(operation))

        assert {ConsumerPositions.fetch(consumer), Repo.all(ParkedStreamMessageRow)} ==
                 {:none, []}
      end

      test "answers the 400 the API spec describes to a position of another database, saving nothing",
           %{conn: conn} do
        consumer = "bot"
        foreign_position = "18446744073709551615-1"

        body =
          Map.merge(
            %{"position" => foreign_position, "event_id" => Ecto.UUID.generate()},
            unquote(Macro.escape(extra))
          )

        expected_status = 400

        conn = post_json(conn, "/api/domain-events/consumers/#{consumer}/#{unquote(path)}", body)

        assert %{"errors" => %{"detail" => _detail}} = json_response(conn, expected_status)
        assert_operation_response(conn, unquote(operation))
        assert ConsumerPositions.fetch(consumer) == :none
      end
    end
  end

  # Records one RosterChanged about the Event `gathering_id` and returns its
  # position.
  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
    {:ok, [published]} = Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    Position.of(published)
  end

  defp hold(conn, consumer, token, gathering_id) do
    post_json(conn, ~p"/api/domain-events/consumers/#{consumer}/held", %{
      "position" => token,
      "event_id" => gathering_id
    })
  end

  defp post_json(conn, path, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end
end
