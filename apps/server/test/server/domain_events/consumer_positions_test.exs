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

    test "returns :none for a consumer that never saved a position" do
      consumer = unique_consumer()

      assert ConsumerPositions.fetch(consumer) == :none
    end
  end

  describe "save/2" do
    # A consumer the stream sent back to the start (a 400 for its
    # Last-Event-ID) saves positions behind the one it saved before.
    test "replaces a later checkpoint with an earlier one" do
      consumer = unique_consumer()
      later = %Position{transaction_id: 742, sequence: 18}
      earlier = %Position{transaction_id: 0, sequence: 3}
      :ok = ConsumerPositions.save(consumer, later)

      :ok = ConsumerPositions.save(consumer, earlier)

      assert ConsumerPositions.fetch(consumer) == {:ok, earlier}
    end
  end

  describe "reset/1" do
    test "clears the consumer's checkpoint and returns its name, leaving the others" do
      consumer = unique_consumer()
      other_consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}
      :ok = ConsumerPositions.save(consumer, position)
      :ok = ConsumerPositions.save(other_consumer, position)

      cleared = ConsumerPositions.reset(consumer)

      assert {cleared, ConsumerPositions.fetch(consumer), ConsumerPositions.fetch(other_consumer)} ==
               {[consumer], :none, {:ok, position}}
    end
  end

  describe "reset_all/0" do
    test "clears every checkpoint and returns the consumers it cleared, in name order" do
      first_consumer = unique_consumer()
      second_consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}
      :ok = ConsumerPositions.save(second_consumer, position)
      :ok = ConsumerPositions.save(first_consumer, position)

      cleared = ConsumerPositions.reset_all()

      assert {cleared, ConsumerPositions.fetch(first_consumer),
              ConsumerPositions.fetch(second_consumer)} ==
               {Enum.sort([first_consumer, second_consumer]), :none, :none}
    end
  end

  # Each test saves under a consumer name of its own, so async tests never
  # wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
