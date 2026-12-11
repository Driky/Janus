defmodule ServerWeb.FrozenEventControllerTest do
  # Not async: the API takes a client's own consumer only, so these tests
  # freeze the bot's Events and save its checkpoint under the consumer
  # "bot", a key no test can make its own (see StreamCrashControllerTest).
  use ServerWeb.ConnCase, async: false

  # Freezing logs a warning, which these tests do not check.
  @moduletag :capture_log

  import Ecto.Query, only: [from: 2]
  import OpenApiSpex.TestAssertions

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEventRow,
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

  describe "POST /api/domain-events/consumers/:consumer/frozen-events/:event_id/retry" do
    # The organizer's Refresh drew the post the head failed to draw: the
    # retry job asks for the head's replay at its next tick.
    test "makes the next retry of the frozen Event due now and answers 204, as the API spec describes",
         %{conn: conn} do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      expected_status = 204

      conn = retry(conn, consumer, gathering_id)

      retried = Repo.get!(FrozenEventRow, frozen.id)

      assert response(conn, expected_status) == ""
      assert_operation_response(conn, "retryFrozenEvent")
      assert DateTime.compare(retried.next_retry_at, frozen.next_retry_at) == :lt
    end

    # It resumed since the bot read it frozen: nothing to do, and nothing
    # for the bot to tell the organizer.
    test "answers 204 for an Event not frozen for the consumer, as the API spec describes", %{
      conn: conn
    } do
      expected_status = 204

      conn = retry(conn, "bot", Ecto.UUID.generate())

      assert response(conn, expected_status) == ""
      assert_operation_response(conn, "retryFrozenEvent")
    end

    # The same rule as every consumer operation: a client asks for its own
    # retries only.
    test "answers the 403 the API spec describes to the web app acting for the bot", %{
      conn: conn
    } do
      consumer = "bot"
      gathering_id = Ecto.UUID.generate()
      {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
      expected_status = 403

      conn = conn |> put_api_token(:web) |> retry(consumer, gathering_id)

      assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
      assert_operation_response(conn, "retryFrozenEvent")
      assert Repo.get!(FrozenEventRow, frozen.id).next_retry_at == frozen.next_retry_at
    end

    test "answers the 422 the API spec describes to an event_id that is not a UUID", %{
      conn: conn
    } do
      malformed_event_id = "picnic"
      expected_pointers = ["/event_id"]

      conn = retry(conn, "bot", malformed_event_id)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, "retryFrozenEvent")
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

      # The outbox row at the position deleted by hand (the checkpoint holds
      # retention back from it) says nothing about the Event: the client's
      # word is taken, and the stream message is held for its Event.
      test "takes the client's Event when the outbox row at the position is gone", %{conn: conn} do
        consumer = "bot"
        gathering_id = Ecto.UUID.generate()
        {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
        gone = record!(gathering_id)
        :ok = delete_outbox_row!(gone)

        body =
          Map.merge(
            %{"position" => Position.to_string(gone), "event_id" => gathering_id},
            unquote(Macro.escape(extra))
          )

        expected_status = 200

        conn = post_json(conn, "/api/domain-events/consumers/#{consumer}/#{unquote(path)}", body)

        held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: gone.sequence)

        assert {conn.status, held.reason, held.frozen_event_id} ==
                 {expected_status, "held", frozen.id}
      end

      # A domain event about no Event cannot be held back for one: the
      # refusal says the stream message is about no Event.
      test "answers 422 to a stream message about no Event, saying so", %{conn: conn} do
        consumer = "bot"
        token = Position.to_string(record!(WireEvent.new("EventPublished", %{})))
        expected_message = "the stream message at this position is about no Event, not this one"

        body =
          Map.merge(
            %{"position" => token, "event_id" => Ecto.UUID.generate()},
            unquote(Macro.escape(extra))
          )

        expected_status = 422

        conn = post_json(conn, "/api/domain-events/consumers/#{consumer}/#{unquote(path)}", body)

        assert %{
                 "errors" => %{
                   "fields" => [%{"pointer" => "/event_id", "message" => ^expected_message}]
                 }
               } = json_response(conn, expected_status)

        assert Repo.all(ParkedStreamMessageRow) == []
      end

      # A UUID names one Event whatever the case of its hex digits.
      test "takes an upper-case Event ID that names the Event the stream message is about", %{
        conn: conn
      } do
        consumer = "bot"
        gathering_id = Ecto.UUID.generate()
        {:ok, frozen} = FrozenEvents.freeze(consumer, record!(gathering_id), gathering_id, @error)
        position = record!(gathering_id)

        body =
          Map.merge(
            %{
              "position" => Position.to_string(position),
              "event_id" => String.upcase(gathering_id)
            },
            unquote(Macro.escape(extra))
          )

        expected_status = 200

        conn = post_json(conn, "/api/domain-events/consumers/#{consumer}/#{unquote(path)}", body)

        held =
          Repo.get_by!(ParkedStreamMessageRow, consumer: consumer, sequence: position.sequence)

        assert {conn.status, held.frozen_event_id} == {expected_status, frozen.id}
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

  # Records one RosterChanged about the Event `gathering_id`, or the domain
  # event `event`, and returns its position.
  # A consumer that runs in the server (`server:...`, such as the
  # archiving policy) freezes nothing and is no API client: no client may
  # freeze, hold back or retry under its name, so its checkpoint and
  # parked records stay the server's own.
  describe "a consumer that runs in the server" do
    for {operation, request} <- [
          {"freezeEvent", :freeze},
          {"holdStreamMessage", :hold},
          {"retryFrozenEvent", :retry}
        ] do
      test "answers the 403 the API spec describes to the bot asking #{operation} for it, changing nothing",
           %{conn: conn} do
        consumer = "server:archive_when_took_place"
        gathering_id = Ecto.UUID.generate()
        token = Position.to_string(record!(gathering_id))
        expected_status = 403

        conn = request(conn, unquote(request), consumer, token, gathering_id)

        assert json_response(conn, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
        assert_operation_response(conn, unquote(operation))

        assert {Repo.aggregate(
                  from(row in FrozenEventRow, where: row.consumer == ^consumer),
                  :count
                ), ConsumerPositions.fetch(consumer)} == {0, :none}
      end
    end
  end

  defp request(conn, :freeze, consumer, token, gathering_id),
    do:
      post_json(conn, "/api/domain-events/consumers/#{consumer}/frozen-events", %{
        "position" => token,
        "event_id" => gathering_id,
        "error" => @error
      })

  defp request(conn, :hold, consumer, token, gathering_id),
    do:
      post_json(conn, "/api/domain-events/consumers/#{consumer}/held", %{
        "position" => token,
        "event_id" => gathering_id
      })

  defp request(conn, :retry, consumer, _token, gathering_id),
    do: retry(conn, consumer, gathering_id)

  defp record!(%WireEvent{} = event) do
    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    Position.of(published)
  end

  defp record!(gathering_id),
    do: record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))

  # Deletes the outbox row at `position`, as a Janus admin could by hand.
  defp delete_outbox_row!(position) do
    {1, _rows} =
      Repo.delete_all(
        from row in Server.DomainEvents.OutboxRow,
          where:
            row.transaction_id == ^position.transaction_id and row.sequence == ^position.sequence
      )

    :ok
  end

  defp retry(conn, consumer, gathering_id),
    do: post(conn, "/api/domain-events/consumers/#{consumer}/frozen-events/#{gathering_id}/retry")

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
