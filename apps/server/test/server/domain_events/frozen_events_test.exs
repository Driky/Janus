defmodule Server.DomainEvents.FrozenEventsTest do
  use Server.DataCase, async: true

  # Freezing logs a warning, which the tests that check it capture
  # themselves.
  @moduletag :capture_log

  alias Server.DomainEvents.{
    ConsumerPositions,
    FrozenEvents,
    Outbox,
    ParkedStreamMessageRow,
    Position
  }

  alias Server.DomainEventsFixture.WireEvent

  @error "The domain event handler Bot.Notify failed on RosterChanged: it returned :error"

  describe "freeze/4" do
    # The stream message a critical handler failed on is the first held
    # back for its Event: a parked stream message of its own reason, tied to
    # the frozen Event, so that retention, the listing, replay and
    # dismissal keep working for it.
    test "parks the stream message as an open held record of the frozen Event, with the error" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      held = Repo.get_by!(ParkedStreamMessageRow, consumer: consumer)

      assert {frozen.status, frozen.event_id, Position.of(held), held.reason,
              held.frozen_event_id, held.status, held.error, held.event_id} ==
               {"frozen", gathering_id, position, "held", frozen.id, "open", @error, gathering_id}
    end

    # The consumer moves past the stream message once the server recorded
    # it, so a restart resumes after it, as after a parking.
    test "saves the consumer's checkpoint at the stream message's position" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)

      {:ok, _frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      assert ConsumerPositions.fetch(consumer) == {:ok, position}
    end

    # The schedule's first delay (config/config.exs): a cause that passes
    # within seconds, such as Discord away for a moment, needs nobody.
    test "sets the first retry 30 seconds after the freeze" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      position = record!(gathering_id)
      first_retry_delay = 30_000

      {:ok, frozen} = FrozenEvents.freeze(consumer, position, gathering_id, @error)

      assert {frozen.retries, DateTime.diff(frozen.next_retry_at, frozen.frozen_at, :millisecond)} ==
               {0, first_retry_delay}
    end

    # During a deploy the old and the new bot both handle the stream: the
    # second freeze of one Event reuses the record the first created.
    test "reuses the frozen record of an Event frozen already for the consumer, holding both stream messages" do
      consumer = unique_consumer()
      gathering_id = Ecto.UUID.generate()
      first = record!(gathering_id)
      second = record!(gathering_id)

      {:ok, frozen} = FrozenEvents.freeze(consumer, first, gathering_id, @error)
      {:ok, again} = FrozenEvents.freeze(consumer, second, gathering_id, @error)

      held = Repo.all(from parked in ParkedStreamMessageRow, where: parked.consumer == ^consumer)

      assert {again.id, Enum.map(held, & &1.frozen_event_id)} ==
               {frozen.id, [frozen.id, frozen.id]}
    end
  end

  # Records one RosterChanged about the Event `gathering_id` in the outbox
  # and returns its position.
  defp record!(gathering_id) do
    event = WireEvent.new("RosterChanged", %{"event_id" => gathering_id})
    {:ok, [published]} = Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    Position.of(published)
  end

  # Each test freezes under a consumer name of its own, so async tests
  # never wait on each other's rows.
  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
