defmodule ServerWeb.DomainEventStreamHttpTest do
  # Each test serves the endpoint on a real port, and the request runs in a
  # process of the server's own, which shares the test's sandbox connection
  # (shared mode, so async: false).
  use Server.DataCase, async: false

  import ExUnit.CaptureLog

  alias Server.DomainEvents
  alias Server.DomainEvents.{ParkedStreamMessages, Position}
  alias Server.DomainEventsFixture.WireEvent
  alias ServerWeb.{SseClient, StreamPosition}

  @path "/api/domain-events"
  @wait 2_000

  # Thousand Island's default: how long a stopping server waits for its
  # open connections to finish before it kills them.
  @shutdown_timeout 15_000

  setup do
    server =
      start_supervised!(
        Supervisor.child_spec(
          {Bandit,
           plug: ServerWeb.Endpoint,
           ip: :loopback,
           port: 0,
           startup_log: false,
           thousand_island_options: [shutdown_timeout: @shutdown_timeout]},
          id: :server
        )
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{port: port}
  end

  # Some SSE libraries send the header empty on their first connect: in the
  # SSE model, an empty Last-Event-ID is no position at all.
  for {label, position_headers} <- [
        {"sends no Last-Event-ID", []},
        {"sends an empty Last-Event-ID", [{"last-event-id", ""}]}
      ] do
    test "streams every domain event from the start of the outbox to a client that #{label}",
         %{port: port} do
      position_headers = unquote(position_headers)
      expected_status = 200
      # Rolled back with the test: only this test's domain events are left.
      _deleted = Repo.query!("DELETE FROM domain_events.outbox")
      {:ok, _result, published} = record([WireEvent.roster_changed(), WireEvent.roster_changed()])
      expected_ids = Enum.map(published, &id_of/1)

      client = SseClient.get(port, @path, request_headers(position_headers), @wait)
      {messages, client} = SseClient.receive_messages(client, 2, &Map.has_key?(&1, "id"), @wait)
      :ok = SseClient.close(client)

      assert client.status == expected_status
      assert Enum.map(messages, & &1["id"]) == expected_ids
    end
  end

  # An SSE client sends the id of the last message it handled when it
  # reconnects, and must not see that message or any before it again.
  test "resumes after the position the client sends as Last-Event-ID", %{port: port} do
    {:ok, _result, [handled, missed]} =
      record([WireEvent.roster_changed(), WireEvent.roster_changed()])

    last_event_id = id_of(handled)
    expected_id = id_of(missed)

    client =
      SseClient.get(port, @path, request_headers([{"last-event-id", last_event_id}]), @wait)

    {[message], client} = SseClient.receive_messages(client, 1, &Map.has_key?(&1, "id"), @wait)
    :ok = SseClient.close(client)

    assert message["id"] == expected_id
  end

  # A bot not yet redeployed still holds a bare sequence an earlier server
  # sent. Every row older than transaction IDs is in transaction 0, so the
  # stream resumes there: it skips none of the domain events recorded since, and
  # the bot deduplicates the ones it already handled on their envelope ID.
  test "resumes in transaction 0 after a bare sequence an earlier server sent", %{port: port} do
    {:ok, _result, published} =
      record([WireEvent.roster_changed(), WireEvent.roster_changed()])

    legacy_last_event_id = Integer.to_string(List.last(published).sequence)
    expected_ids = Enum.map(published, &id_of/1)

    client =
      SseClient.get(
        port,
        @path,
        request_headers([{"last-event-id", legacy_last_event_id}]),
        @wait
      )

    {messages, client} = SseClient.receive_messages(client, 2, &Map.has_key?(&1, "id"), @wait)
    :ok = SseClient.close(client)

    assert Enum.map(messages, & &1["id"]) == expected_ids
  end

  # The rows recorded before transaction IDs were stored sit in transaction
  # 0, in their old sequence order, and a bot not yet redeployed holds a
  # bare sequence among them: the stream sends the rows of transaction 0
  # above it, none at or below it, then every row recorded since.
  test "resumes after a bare sequence among the rows of transaction 0, then sends the rows recorded since",
       %{port: port} do
    # Rolled back with the test: only this test's rows are left.
    _deleted = Repo.query!("DELETE FROM domain_events.outbox")
    handled_sequence = insert_legacy_row!()
    missed_sequence = insert_legacy_row!()
    {:ok, _result, [recorded]} = record([WireEvent.roster_changed()])
    legacy_last_event_id = Integer.to_string(handled_sequence)
    expected_ids = ["0-#{missed_sequence}", id_of(recorded)]

    client =
      SseClient.get(
        port,
        @path,
        request_headers([{"last-event-id", legacy_last_event_id}]),
        @wait
      )

    {messages, client} = SseClient.receive_messages(client, 2, &Map.has_key?(&1, "id"), @wait)
    :ok = SseClient.close(client)

    assert Enum.map(messages, & &1["id"]) == expected_ids
  end

  # The check for a position from another database reads the database,
  # which can be away for a moment (Postgres restarting, a pool checkout
  # timing out). The stream is served then, as the stream itself waits for
  # the database, and the client's next reconnect checks again. Here
  # another process holds the test's connection, so the check waits in the
  # pool's queue until the pool drops it.
  test "serves the stream when the database cannot say whether a position is another database's",
       %{port: port} do
    expected_status = 200
    # Past the pool dropping the queued check, about a second.
    held_wait = 5_000
    {:ok, _result, [handled]} = record([WireEvent.roster_changed()])
    last_event_id = id_of(handled)

    {client, log} =
      with_log(fn ->
        release = hold_connection()

        client =
          SseClient.get(
            port,
            @path,
            request_headers([{"last-event-id", last_event_id}]),
            held_wait
          )

        :ok = release.()
        :ok = SseClient.close(client)
        client
      end)

    assert client.status == expected_status

    assert log =~
             "domain event stream could not check whether position #{last_event_id} " <>
               "comes from another database, so it serves it"
  end

  # A position in transaction 0 (the start, or a bare sequence an earlier
  # server sent) can never be another database's: no transaction this
  # database hands out has ID 0. So the check costs no query on a fresh
  # connect, and says nothing while the database is away.
  test "does not ask the database whether a position in transaction 0 is another database's",
       %{port: port} do
    expected_status = 200
    # The start, which the stream never warns is past the outbox's end.
    start_last_event_id = "0-0"
    # Past the pool dropping a queued query, about a second.
    held_wait = 5_000

    {client, log} =
      with_log(fn ->
        release = hold_connection()

        client =
          SseClient.get(
            port,
            @path,
            request_headers([{"last-event-id", start_last_event_id}]),
            held_wait
          )

        :ok = release.()
        :ok = SseClient.close(client)
        client
      end)

    assert client.status == expected_status
    refute log =~ "domain event stream could not check whether position"
  end

  # The bot restarting, or a deploy, closes the connection: routine. The
  # next keep-alive fails to write, and the request ends without a crash
  # or an error in the log.
  test "ends the request quietly once the client closes the connection", %{port: port} do
    request_stop = [:bandit, :request, :stop]
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [request_stop])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)

    {_result, log} =
      with_log(fn ->
        client = SseClient.get(port, @path, request_headers(), @wait)

        {[_retry], client} =
          SseClient.receive_messages(client, 1, &Map.has_key?(&1, "retry"), @wait)

        :ok = SseClient.close(client)

        assert_receive {^request_stop, ^telemetry_ref, _measurements, _metadata}, @wait
      end)

    assert log == ""
  end

  # Bandit compresses a chunked response for a client that prefers deflate,
  # which would hold messages back until a compressed block fills.
  test "sends the stream uncompressed to a client that accepts deflate", %{port: port} do
    accept_encoding = "deflate"

    client =
      SseClient.get(port, @path, request_headers([{"accept-encoding", accept_encoding}]), @wait)

    :ok = SseClient.close(client)

    refute List.keymember?(client.headers, "content-encoding", 0)
  end

  # A deploy stops the old container while the bot is connected: the stream
  # must end at once, rather than hold the shutdown for the whole timeout,
  # and the bot reconnects to the new container with its Last-Event-ID.
  test "ends the stream at once when the server shuts down", %{port: port} do
    # Well under the shutdown timeout, which a stream that did not end
    # would hold the shutdown for.
    prompt_ms = 2_000

    client = SseClient.get(port, @path, request_headers(), @wait)
    {[_retry], _client} = SseClient.receive_messages(client, 1, &Map.has_key?(&1, "retry"), @wait)

    {stop_us, :ok} = :timer.tc(fn -> stop_supervised(:server) end)

    assert div(stop_us, 1_000) < prompt_ms
  end

  # Holds the test's database connection in a process of its own until the
  # returned function releases it. Meanwhile a query from any other process
  # waits in the pool's queue, which drops it after about a second. The
  # holder runs under the test's supervisor, so a test that fails before
  # releasing it still stops it, and the connection goes back.
  defp hold_connection do
    test = self()

    holder =
      start_supervised!(
        {Task,
         fn ->
           Repo.checkout(fn ->
             send(test, {:holding, self()})

             receive do
               :release -> :ok
             end
           end)

           send(test, {:released, self()})
         end}
      )

    assert_receive {:holding, ^holder}, @wait

    fn ->
      send(holder, :release)
      assert_receive {:released, ^holder}, @wait
      :ok
    end
  end

  # The one place this module sets transaction_id by hand: a row as the
  # migration that added transaction IDs left those recorded before it, in
  # transaction 0. Returns its sequence.
  defp insert_legacy_row! do
    %{rows: [[sequence]]} =
      Repo.query!(
        "INSERT INTO domain_events.outbox (transaction_id, type, payload, event_version) " <>
          "VALUES ('0', 'RosterChanged', $1, 1) RETURNING sequence",
        [%{event_id: Ecto.UUID.generate()}]
      )

    sequence
  end

  # The stream sends the replays of the requesting client, the consumer
  # named after it.
  @tag :capture_log
  test "sends the requesting client its replays", %{port: port} do
    {:ok, _result, [parked]} = record([WireEvent.roster_changed()])
    position = Position.of(parked)
    _record = ParkedStreamMessages.park("bot", position, "** (RuntimeError) boom", 3)
    {:ok, _replaying} = ParkedStreamMessages.replay("bot", position, "ada")
    headers = request_headers([{"last-event-id", id_of(parked)}])

    client = SseClient.get(port, @path, headers, @wait)
    {[message], client} = SseClient.receive_messages(client, 1, &Map.has_key?(&1, "data"), @wait)
    :ok = SseClient.close(client)

    assert {message["event"], JSON.decode!(message["data"])["position"]} ==
             {"replay", id_of(parked)}
  end

  defp id_of(published), do: StreamPosition.event_id(Position.of(published))

  defp record(events),
    do:
      DomainEvents.transact(fn ->
        {:ok, :recorded, Server.DomainEventsFixture.versioned(events)}
      end)

  defp request_headers(extra \\ []) do
    token = :janus_server |> Application.fetch_env!(:api_tokens) |> Keyword.fetch!(:bot)
    [{"authorization", "Bearer " <> token}, {"accept", "text/event-stream"} | extra]
  end
end
