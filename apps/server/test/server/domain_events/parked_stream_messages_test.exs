defmodule Server.DomainEvents.ParkedStreamMessagesTest do
  use Server.DataCase, async: true

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{Outbox, ParkedStreamMessages, Position}
  alias Server.DomainEventsFixture.WireEvent

  @error "** (RuntimeError) the stream could not get past it"
  @crashes 3

  describe "park/4" do
    # Record, don't reconstruct: once the record is closed, retention may
    # delete the outbox row, and the record must still say what it was.
    test "copies the domain event type, the envelope ID and the Event it is about from the outbox row" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      published = record!(WireEvent.new("RosterChanged", %{"event_id" => gathering_id}))
      expected = {"RosterChanged", published.event_id, gathering_id}

      parked = ParkedStreamMessages.park(consumer, Position.of(published), @error, @crashes)

      assert {parked.type, parked.envelope_id, parked.event_id} == expected
    end

    # Every payload about an Event names it event_id, as a UUID; a domain
    # event about none, or one whose event_id is something else, is about
    # no Event.
    for {label, payload} <- [
          {"no event_id", %{"forum_channel_id" => "1234"}},
          {"an event_id that is no UUID", %{"event_id" => 42}},
          {"an event_id string that is no UUID", %{"event_id" => "the summer party"}}
        ] do
      test "records no Event for a payload with #{label}" do
        consumer = unique_consumer()
        published = record!(WireEvent.new("ForumChannelSet", unquote(Macro.escape(payload))))

        parked = ParkedStreamMessages.park(consumer, Position.of(published), @error, @crashes)

        assert parked.event_id == nil
      end
    end
  end

  describe "park/4, with no outbox row at the position" do
    # The consumer's checkpoint holds retention back from the row it is
    # handling, so this takes a consumer that reports a position it was
    # never sent, or one that read without a checkpoint while retention
    # deleted the row under it.
    test "parks it without a type, an envelope ID or an Event, and warns" do
      consumer = unique_consumer()
      position = %Position{transaction_id: 742, sequence: 18}

      expected_warning =
        "[warning] parked the stream message at position 742-18 for consumer #{consumer}, " <>
          "but the outbox holds no row there: its domain event type, envelope ID and Event " <>
          "are unknown"

      {parked, log} =
        with_log(fn -> ParkedStreamMessages.park(consumer, position, @error, @crashes) end)

      assert {parked.type, parked.envelope_id, parked.event_id} == {nil, nil, nil}
      assert log =~ expected_warning
    end
  end

  # Records one domain event in the outbox and returns it as published.
  defp record!(event) do
    {:ok, [published]} = Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    published
  end

  # Each test parks under a consumer name of its own, so async tests never
  # wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
