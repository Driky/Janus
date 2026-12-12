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

    # Another run holds the claim, its lease not over: it may be doing
    # the effect right now (a second bot of an overlapping deploy), so
    # this one must not.
    test "answers held while another claimant's lease is not over" do
      consumer = unique_consumer()
      key = key()
      {:ok, :first} = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)

      claim = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)

      assert claim == {:ok, :held}
    end

    # A run claimed it and never completed it (killed at its timeout, or a
    # bot stopped by a deploy) before its lease ended: it may have done
    # part of the effect, which the new claimant looks for.
    test "answers resumed once another claimant's lease is over and it never completed" do
      consumer = unique_consumer()
      key = key()
      {:ok, :first} = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)
      end_lease!(consumer, key)

      claim = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)

      assert {:ok, {:resumed, %DateTime{}}} = claim
    end

    # A run that resumes looks for what was done from the first claim on,
    # the earliest any of the effect can have been done: however long the
    # Event was frozen before, and whichever run claimed last.
    test "answers resumed with the instant the effect was first claimed" do
      consumer = unique_consumer()
      key = key()
      first_claimed_at = ~U[2026-12-10 08:00:00.000000Z]
      {:ok, :first} = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)
      set_first_claimed_at!(consumer, key, first_claimed_at)
      end_lease!(consumer, key)

      claim = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)

      assert claim == {:ok, {:resumed, first_claimed_at}}
    end

    # The claimant's own run claims again while its lease holds: the bot
    # tries a confirm request once more, whole, after a failure that may
    # pass, and its first attempt may have posted part of it.
    test "answers resumed to its own claimant while its lease is not over" do
      consumer = unique_consumer()
      key = key()
      claimant = Ecto.UUID.generate()
      {:ok, :first} = OneTimeEffects.claim(consumer, key, claimant, @lease_ms)

      claim = OneTimeEffects.claim(consumer, key, claimant, @lease_ms)

      assert {:ok, {:resumed, %DateTime{}}} = claim
    end
  end

  describe "complete/2" do
    # The effect is done whole: no run does it again, whoever claims it,
    # however late.
    test "makes every later claim answer completed" do
      consumer = unique_consumer()
      key = key()
      {:ok, :first} = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)
      :ok = OneTimeEffects.complete(consumer, key)
      end_lease!(consumer, key)

      claim = OneTimeEffects.claim(consumer, key, Ecto.UUID.generate(), @lease_ms)

      assert claim == {:ok, :completed}
    end
  end

  # The one-time effect of the EventScheduled of an Event, at its Event
  # version.
  defp key, do: %{effect: @effect, event_id: Ecto.UUID.generate(), event_version: @event_version}

  # The lease of the claim of `key` ended a second ago.
  defp end_lease!(consumer, key) do
    Repo.query!(
      "UPDATE domain_events.one_time_effects SET lease_expires_at = now() - interval '1 second' " <>
        "WHERE consumer = $1 AND effect = $2 AND event_id = $3::uuid AND event_version = $4",
      [consumer, key.effect, Ecto.UUID.dump!(key.event_id), key.event_version]
    )
  end

  # The claim of `key` was first taken at `first_claimed_at`.
  defp set_first_claimed_at!(consumer, key, first_claimed_at) do
    Repo.query!(
      "UPDATE domain_events.one_time_effects SET first_claimed_at = $5 " <>
        "WHERE consumer = $1 AND effect = $2 AND event_id = $3::uuid AND event_version = $4",
      [consumer, key.effect, Ecto.UUID.dump!(key.event_id), key.event_version, first_claimed_at]
    )
  end

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
