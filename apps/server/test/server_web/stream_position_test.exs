defmodule ServerWeb.StreamPositionTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.DomainEvents.Position
  alias ServerWeb.StreamPosition

  @max_transaction_id 18_446_744_073_709_551_615
  @max_sequence 9_223_372_036_854_775_807

  # A client sends back the ID it got, so every position the stream can
  # send must read back as itself.
  property "reads back every position from the event ID it is sent as" do
    check all transaction_id <- integer(0..@max_transaction_id),
              sequence <- integer(0..@max_sequence) do
      position = %Position{transaction_id: transaction_id, sequence: sequence}

      assert StreamPosition.parse(StreamPosition.event_id(position)) == {:ok, position}
    end
  end

  test "sends a position as its transaction ID and sequence, joined by a hyphen" do
    position = %Position{transaction_id: 742, sequence: 18}
    expected_event_id = "742-18"

    assert StreamPosition.event_id(position) == expected_event_id
  end

  test "reads a bare sequence, as an earlier server sent it, as that sequence in transaction 0" do
    legacy_event_id = "42"
    expected = %Position{transaction_id: 0, sequence: 42}

    assert StreamPosition.parse(legacy_event_id) == {:ok, expected}
  end
end
