defmodule Server.DomainEvents.StreamCrashesTest do
  use Server.DataCase, async: true

  alias Server.DomainEvents.{Position, StreamCrashes}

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

  # Each test reports under a consumer name of its own, so async tests
  # never wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
