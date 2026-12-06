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
  end

  # Each test reports under a consumer name of its own, so async tests
  # never wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
