defmodule Server.DomainEvents.OneTimeEffects do
  @moduledoc """
  The one-time effects of the outbox's durable consumers, claimed and
  completed, in `domain_events.one_time_effects`: one record per
  consumer, effect and domain event, the domain event named by its Event
  and the Event version it produced, which names exactly one domain event
  of the Event.

  A one-time effect, such as the bot's confirm request (a mention of
  everyone Interested), must be done once per domain event. A consumer
  may be handed a domain event more than once (at least once delivery, a
  replay, the retry of a frozen Event), which a lookup of what was done
  could absorb, but two bots of an overlapping deploy both live on the
  stream handle it at once: both would look, find nothing and both do it.
  So a run claims the effect first (`claim/4`), and the server answers
  what it may do:

  - `:first`: no run claimed it before, so none can have done any of it:
    the run holds it and does it whole, without looking for what was done.
  - `:resumed`: a run claimed it and never completed it, and its lease is
    over (it was killed, or its bot stopped), or the run is the claimant
    itself trying once more: it holds it now, and may find part of the
    effect done, so it does only what is missing. It is answered when
    the effect was first claimed, the earliest any of it can have been
    done, from which on it looks for what was.
  - `:held`: another run holds it and its lease is not over: it may be
    doing it right now, so this run does nothing of it. The bot's handler
    then fails, which as a critical handler freezes the Event, and the
    server's retry, 30 seconds later with the defaults, finds it completed, or
    resumes it once the lease is over.
  - `:completed`: a run did it whole (`complete/2`): no run does any of it
    again.

  The claim is one statement, an insert that takes the record it
  conflicts with only when it may, so two claims at once never both take
  it: the second waits for the first's row lock, then sees its lease. The
  lease is the consumer's to choose, and outlasts the longest a run may
  take, with a margin for its last requests to land; the times are the
  database's, so the servers' and the bots' clocks do not matter. The
  claimant is a name the run makes up, so a run that claims again after a
  failure that may pass resumes its own claim rather than wait for its
  lease.

  The table is a consumer's bookkeeping of what it did with a domain
  event, as its checkpoint is, so it lives in the outbox's schema, and
  touches no other table: no lock order with the frozen records,
  checkpoints, crash records or parked records applies. A record is kept
  as long as its domain event's outbox row, and deleted by retention
  (`Server.DomainEvents.Retention`) once the row is gone, since no
  consumer can be handed that domain event again.
  """

  alias Server.Repo

  @typedoc """
  Which one-time effect: the effect's name, as the consumer gives it, and
  the domain event it is the effect of, named by its Event and the Event
  version it produced.
  """
  @type key :: %{effect: String.t(), event_id: Ecto.UUID.t(), event_version: pos_integer()}

  @typedoc """
  What a claim answers; a resumed claim with when the effect was first
  claimed, at the database's time, the earliest any of it can have been
  done.
  """
  @type claim :: :first | {:resumed, first_claimed_at :: DateTime.t()} | :held | :completed

  # Whether a claim takes the record it conflicts with: its lease is
  # over, or the claim is its own claimant's.
  @taken "(effect.state = 'claimed' AND " <>
           "(effect.lease_expires_at <= now() OR effect.claimant = EXCLUDED.claimant))"

  @claim """
  INSERT INTO domain_events.one_time_effects AS effect
    (consumer, effect, event_id, event_version, state, claimant, claims, first_claimed_at,
     claimed_at, lease_expires_at)
  VALUES ($1, $2, $3::uuid, $4, 'claimed', $5, 1, now(), now(),
    now() + $6 * interval '1 millisecond')
  ON CONFLICT (consumer, effect, event_id, event_version) DO UPDATE SET
    claimant = CASE WHEN #{@taken}
      THEN EXCLUDED.claimant ELSE effect.claimant END,
    claims = CASE WHEN #{@taken}
      THEN effect.claims + 1 ELSE effect.claims END,
    claimed_at = CASE WHEN #{@taken}
      THEN EXCLUDED.claimed_at ELSE effect.claimed_at END,
    lease_expires_at = CASE WHEN #{@taken}
      THEN EXCLUDED.lease_expires_at ELSE effect.lease_expires_at END
  RETURNING state, claimant, claims, first_claimed_at
  """

  @doc """
  Claims the one-time effect `key` of `consumer` for the run `claimant`,
  holding it `lease_ms` milliseconds from now when it takes it, and
  answers what the run may do (see the moduledoc).
  """
  @spec claim(String.t(), key(), String.t(), pos_integer()) :: {:ok, claim()}
  def claim(consumer, key, claimant, lease_ms) do
    %{rows: [[state, holder, claims, first_claimed_at]]} =
      Repo.query!(@claim, [
        consumer,
        key.effect,
        Ecto.UUID.dump!(key.event_id),
        key.event_version,
        claimant,
        lease_ms
      ])

    cond do
      state == "completed" -> {:ok, :completed}
      holder != claimant -> {:ok, :held}
      claims == 1 -> {:ok, :first}
      true -> {:ok, {:resumed, first_claimed_at}}
    end
  end

  @complete """
  UPDATE domain_events.one_time_effects SET state = 'completed', completed_at = now()
  WHERE consumer = $1 AND effect = $2 AND event_id = $3::uuid AND event_version = $4
    AND state = 'claimed'
  """

  @doc """
  Records the one-time effect `key` of `consumer` as done whole, once the
  run that claimed it did all of it, whoever holds its claim now: a run
  that resumed it after this one's lease ended then finds it all done. An
  effect with no claim, or completed already, is left as it is: a run
  completes only what it claimed.
  """
  @spec complete(String.t(), key()) :: :ok
  def complete(consumer, key) do
    _completed =
      Repo.query!(@complete, [
        consumer,
        key.effect,
        Ecto.UUID.dump!(key.event_id),
        key.event_version
      ])

    :ok
  end
end
