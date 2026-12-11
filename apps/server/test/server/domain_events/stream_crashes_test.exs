defmodule Server.DomainEvents.StreamCrashesTest do
  use Server.DataCase, async: true

  # Parking and refusing log errors and warnings, which the tests that
  # check them capture themselves.
  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{
    ConsumerPositions,
    Outbox,
    ParkedStreamMessages,
    Position,
    StreamCrashes,
    StreamCrashRow
  }

  alias Server.DomainEventsFixture.WireEvent

  describe "report/3" do
    test "counts the crashes in a row at one position" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}
      error = "** (RuntimeError) the stream could not get past it"
      expected_report = {:ok, %{crashes: 2, parked: false}}
      {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, position, error)

      report = StreamCrashes.report(consumer, position, error)

      assert report == expected_report
    end

    # "In a row at the same position": a stream that got past one stream
    # message and crashed on another has crashed once on the new one.
    test "starts the count over at a crash at another position" do
      consumer = unique_consumer()
      first_position = %Position{transaction_id: 742, sequence: 18}
      other_position = %Position{transaction_id: 742, sequence: 19}
      error = "** (RuntimeError) the stream could not get past it"
      expected_report = {:ok, %{crashes: 1, parked: false}}
      {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, first_position, error)
      {:ok, %{crashes: 2}} = StreamCrashes.report(consumer, first_position, error)

      report = StreamCrashes.report(consumer, other_position, error)

      assert report == expected_report
    end
  end

  describe "report/3, at the third crash in a row" do
    # Parking, the checkpoint's move and the crash record's removal go
    # together: the consumer resumes after the stream message it could not
    # get past, and a later crash there counts afresh.
    test "parks the stream message, saves the consumer's checkpoint at it and removes the crash record" do
      consumer = unique_consumer()
      position = record_stream_message!()
      error = "** (RuntimeError) the stream could not get past it"
      expected_report = {:ok, %{crashes: 3, parked: true}}
      expected_parked = [{position, "open", error, 3}]
      {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, position, error)
      {:ok, %{crashes: 2}} = StreamCrashes.report(consumer, position, error)

      report = StreamCrashes.report(consumer, position, error)

      parked =
        for message <- ParkedStreamMessages.list(consumer: consumer),
            do: {Position.of(message), message.status, message.error, message.crashes}

      assert {report, ConsumerPositions.fetch(consumer), Repo.get(StreamCrashRow, consumer),
              parked} == {expected_report, {:ok, position}, nil, expected_parked}
    end

    # Two servers side by side during a rolling deploy both run a consumer
    # that runs in the server: the one that parks a domain event behind
    # the checkpoint the other saved further along must not move it back.
    test "keeps a later checkpoint of a consumer that runs in the server" do
      consumer = "server:" <> unique_consumer()
      position = record_stream_message!()
      later = %Position{position | sequence: position.sequence + 1}
      error = "** (RuntimeError) the stream could not get past it"
      :ok = ConsumerPositions.advance(consumer, later)

      for _crash <- 1..3, do: StreamCrashes.report(consumer, position, error)

      assert ConsumerPositions.fetch(consumer) == {:ok, later}
    end

    # The bot's stream resumes after the stream message it parks, wherever
    # its checkpoint was, as its saves do (`ConsumerPositions.save/2`).
    test "saves an API client's checkpoint at the stream message it parks, behind a later one" do
      consumer = unique_consumer()
      position = record_stream_message!()
      later = %Position{position | sequence: position.sequence + 1}
      error = "** (RuntimeError) the stream could not get past it"
      :ok = ConsumerPositions.save(consumer, later)

      for _crash <- 1..3, do: StreamCrashes.report(consumer, position, error)

      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end
  end

  describe "report/3, once it parks" do
    # An alert is wired to it once alerting exists.
    @tag :capture_log
    test "emits a telemetry event with the crash count, the consumer, the position and what the stream message is" do
      parked_event = [:server, :domain_events, :stream_message, :parked]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [parked_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      published = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
      position = Position.of(published)
      error = "** (RuntimeError) the stream could not get past it"

      expected_metadata = %{
        consumer: consumer,
        position: Position.to_string(position),
        type: "RosterChanged",
        envelope_id: published.event_id,
        event_id: gathering_id
      }

      crash_three_times(consumer, position, error)

      assert_received {^parked_event, ^telemetry_ref, %{count: 1, crashes: 3}, ^expected_metadata}
    end
  end

  describe "report/3, once it parks, in the log" do
    test "logs an error naming the stream message, the error and the functions a Janus admin lists, replays and dismisses it with" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      published = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
      position = Position.of(published)
      token = Position.to_string(position)
      error = "** (RuntimeError) the stream could not get past it"

      expected_line =
        "[error] parked the stream message at position #{token} of consumer #{consumer} " <>
          "after 3 crashes in a row: RosterChanged, envelope ID #{published.event_id}, about " <>
          "Event #{gathering_id}. The consumer moves past it. Last error: #{error}. List the " <>
          "parked stream messages with bin/server eval " <>
          ~s|'Server.Release.parked_stream_messages("#{consumer}")', replay this one with | <>
          ~s|bin/server eval 'Server.Release.replay_parked_stream_message("#{consumer}", | <>
          ~s|"#{token}", "<Janus admin>")' or dismiss it with bin/server eval | <>
          ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>", "<reason>")'|

      log = capture_log(fn -> crash_three_times(consumer, position, error) end)

      assert log =~ expected_line
    end
  end

  describe "report/3, once it parks, with a checkpoint saved at once" do
    # A server parking a domain event while the other saves the checkpoint
    # at or past it, having handled it, writes the same checkpoint and
    # crash record, as does a client's stream saving its checkpoint while
    # its crash is counted. Every one of these writes takes the consumer's
    # advisory lock first, then the checkpoint, then the crash record, the
    # one order every write touching a frozen Event takes too, so none
    # waits on another in a circle.
    for {label, consumer_prefix, save} <- [
          {"a consumer that runs in the server, saving forward only", "server:", :advance},
          {"an API client's stream, replacing its checkpoint", "", :save}
        ] do
      test "takes the consumer's lock, then the checkpoint, then the crash record, as a checkpoint's save does, for #{label}" do
        consumer = unquote(consumer_prefix) <> unique_consumer()
        position = record_stream_message!()
        error = "** (RuntimeError) the stream could not get past it"
        expected_order = ["pg_advisory_xact_lock", "consumer_positions", "stream_crashes"]
        {:ok, %{parked: false}} = StreamCrashes.report(consumer, position, error)
        {:ok, %{parked: false}} = StreamCrashes.report(consumer, position, error)

        parking_order =
          tables_written(fn -> StreamCrashes.report(consumer, position, error) end)

        saving_order =
          tables_written(fn ->
            apply(ConsumerPositions, unquote(save), [consumer, position])
          end)

        assert {parking_order, saving_order} == {expected_order, expected_order}
      end
    end
  end

  @doc false
  # Forwards to the test the SQL of the statements its own process runs,
  # not those of the tests running beside it.
  def forward_own_statement(_event, _measurements, %{query: sql}, test_pid)
      when test_pid == self(),
      do: send(test_pid, {:statement, sql})

  def forward_own_statement(_event, _measurements, _metadata, _test_pid), do: :ok

  # The consumer's advisory lock and the checkpoint's and the crash
  # record's tables, in the order `run`'s statements first name them.
  defp tables_written(run) do
    handler_id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        &__MODULE__.forward_own_statement/4,
        self()
      )

    _result = run.()
    :ok = :telemetry.detach(handler_id)

    statements()
    |> Enum.flat_map(&Regex.scan(~r/pg_advisory_xact_lock|consumer_positions|stream_crashes/, &1))
    |> List.flatten()
    |> Enum.uniq()
  end

  defp statements do
    receive do
      {:statement, sql} -> [sql | statements()]
    after
      0 -> []
    end
  end

  defp crash_three_times(consumer, position, error) do
    {:ok, %{parked: false}} = StreamCrashes.report(consumer, position, error)
    {:ok, %{parked: false}} = StreamCrashes.report(consumer, position, error)
    {:ok, %{parked: true}} = StreamCrashes.report(consumer, position, error)
    :ok
  end

  # Records one stream message in the outbox and returns its position.
  defp record_stream_message!, do: Position.of(record!(WireEvent.roster_changed()))

  defp record!(event) do
    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append(Server.DomainEventsFixture.versioned([event]))} end)

    published
  end

  # Each test reports under a consumer name of its own, so async tests
  # never wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
