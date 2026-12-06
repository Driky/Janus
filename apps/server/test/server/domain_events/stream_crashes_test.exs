defmodule Server.DomainEvents.StreamCrashesTest do
  use Server.DataCase, async: true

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
  end

  # Records one stream message in the outbox and returns its position.
  defp record_stream_message! do
    {:ok, [published]} =
      Repo.transact(fn -> {:ok, Outbox.append([WireEvent.roster_changed()])} end)

    Position.of(published)
  end

  # Each test reports under a consumer name of its own, so async tests
  # never wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
