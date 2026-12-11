defmodule Server.DomainEvents.OneTimeEffectsTest do
  use Server.DataCase, async: true

  alias Server.DomainEvents.OneTimeEffects

  @effect "confirm_request"
  @event_version 7
  @lease_ms 25_000

  describe "claim/4" do
    # No consumer's run ever claimed the effect of this domain event, so
    # nothing of it can have been done: the claimant does it whole.
    test "answers first when the effect was never claimed" do
      consumer = unique_consumer()
      claimant = Ecto.UUID.generate()

      claim = OneTimeEffects.claim(consumer, key(), claimant, @lease_ms)

      assert claim == {:ok, :first}
    end
  end

  # The one-time effect of the EventScheduled of an Event, at its Event
  # version.
  defp key, do: %{effect: @effect, event_id: Ecto.UUID.generate(), event_version: @event_version}

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
