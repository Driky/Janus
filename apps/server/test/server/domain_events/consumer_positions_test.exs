defmodule Server.DomainEvents.ConsumerPositionsTest do
  use Server.DataCase, async: true

  # Parking and refusing log errors and warnings, which the tests that
  # check them capture themselves.
  @moduletag :capture_log

  alias Server.DomainEvents.{ConsumerPositions, Position, StreamCrashes, StreamCrashRow}

  @crash_error "** (RuntimeError) the stream could not get past it"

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

  describe "advance/2" do
    # Two servers side by side during a rolling deploy run the same
    # consumer: the one that lags behind must not move the checkpoint
    # back, before a row the other one parked.
    test "keeps a later checkpoint when given an earlier position" do
      consumer = unique_consumer()
      later = %Position{transaction_id: 742, sequence: 18}
      earlier = %Position{transaction_id: 742, sequence: 17}
      :ok = ConsumerPositions.save(consumer, later)

      :ok = ConsumerPositions.advance(consumer, earlier)

      assert ConsumerPositions.fetch(consumer) == {:ok, later}
    end

    # The row-value comparison orders by transaction ID first: a later
    # transaction comes after, whatever its sequence.
    for {label, saved} <- [
          {"later in the same transaction", {742, 19}},
          {"in a later transaction with a lower sequence", {743, 1}}
        ] do
      test "moves the checkpoint forward to a position #{label}" do
        stored = %Position{transaction_id: 742, sequence: 18}
        consumer = unique_consumer()
        {transaction_id, sequence} = unquote(saved)
        later = %Position{transaction_id: transaction_id, sequence: sequence}
        :ok = ConsumerPositions.save(consumer, stored)

        :ok = ConsumerPositions.advance(consumer, later)

        assert ConsumerPositions.fetch(consumer) == {:ok, later}
      end
    end

    test "saves a checkpoint for a consumer that has none" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      :ok = ConsumerPositions.advance(consumer, position)

      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end

    # The consumer got past the domain event it crashed on, so a later
    # crash there no longer counts as one more in a row.
    test "removes the consumer's crash record when it moves the checkpoint past it" do
      consumer = unique_consumer()
      stored = %Position{transaction_id: 742, sequence: 17}
      crash_position = %Position{transaction_id: 742, sequence: 18}
      later = %Position{transaction_id: 742, sequence: 19}
      :ok = ConsumerPositions.save(consumer, stored)
      {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, crash_position, @crash_error)

      :ok = ConsumerPositions.advance(consumer, later)

      assert Repo.get(StreamCrashRow, consumer) == nil
    end
  end

  describe "save/2, with a crash record" do
    # The stream got past the stream message it crashed on, so a later
    # crash there no longer counts as one more in a row.
    for {label, saved} <- [
          {"at", {742, 18}},
          {"past", {742, 19}},
          {"in a later transaction past", {743, 1}}
        ] do
      test "removes the consumer's crash record when it saves a position #{label} it" do
        consumer = unique_consumer()
        crash_position = %Position{transaction_id: 742, sequence: 18}
        {transaction_id, sequence} = unquote(saved)
        saved_position = %Position{transaction_id: transaction_id, sequence: sequence}
        {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, crash_position, @crash_error)

        :ok = ConsumerPositions.save(consumer, saved_position)

        assert Repo.get(StreamCrashRow, consumer) == nil
      end
    end
  end

  describe "save/2, before a crash record" do
    # The overlapping old bot of a deploy can save an older position while
    # the new one crashes: the crashes still come in a row.
    test "keeps the consumer's crash record when it saves a position before it" do
      consumer = unique_consumer()
      crash_position = %Position{transaction_id: 742, sequence: 18}
      earlier_position = %Position{transaction_id: 742, sequence: 17}
      expected_crashes = 1
      {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, crash_position, @crash_error)

      :ok = ConsumerPositions.save(consumer, earlier_position)

      assert %StreamCrashRow{crashes: ^expected_crashes} = Repo.get(StreamCrashRow, consumer)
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

  describe "reset/1, with a crash record" do
    # A consumer sent back to the start counts its crashes afresh.
    test "removes the consumer's crash record, leaving the others'" do
      consumer = unique_consumer()
      other_consumer = unique_consumer()
      crash_position = %Position{transaction_id: 742, sequence: 18}
      {:ok, %{crashes: 1}} = StreamCrashes.report(consumer, crash_position, @crash_error)
      {:ok, %{crashes: 1}} = StreamCrashes.report(other_consumer, crash_position, @crash_error)

      _cleared = ConsumerPositions.reset(consumer)

      assert {Repo.get(StreamCrashRow, consumer),
              Repo.get(StreamCrashRow, other_consumer).consumer} ==
               {nil, other_consumer}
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

  describe "reset_all/0, with crash records" do
    test "removes every consumer's crash record" do
      first_consumer = unique_consumer()
      second_consumer = unique_consumer()
      crash_position = %Position{transaction_id: 742, sequence: 18}
      {:ok, %{crashes: 1}} = StreamCrashes.report(first_consumer, crash_position, @crash_error)
      {:ok, %{crashes: 1}} = StreamCrashes.report(second_consumer, crash_position, @crash_error)

      _cleared = ConsumerPositions.reset_all()

      assert {Repo.get(StreamCrashRow, first_consumer), Repo.get(StreamCrashRow, second_consumer)} ==
               {nil, nil}
    end
  end

  # Each test saves under a consumer name of its own, so async tests never
  # wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
