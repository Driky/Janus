defmodule Server.DomainEvents.ConsumerPositionsTest do
  use Server.DataCase, async: true

  alias Server.DomainEvents.{ConsumerPositions, Position}

  describe "fetch/1" do
    test "returns the position a consumer saved" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      :ok = ConsumerPositions.save(consumer, position)

      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end
  end

  # Each test saves under a consumer name of its own, so async tests never
  # wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
