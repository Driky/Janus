defmodule Server.DomainEvents.OneTimeEffects do
  @moduledoc """
  The one-time effects of the outbox's durable consumers, claimed and
  completed, in `domain_events.one_time_effects`.
  """

  alias Server.Repo

  @typedoc """
  Which one-time effect: the effect's name, as the consumer gives it, and
  the domain event it is the effect of, named by its Event and the Event
  version it produced.
  """
  @type key :: %{effect: String.t(), event_id: Ecto.UUID.t(), event_version: pos_integer()}

  @typedoc "What a claim answers."
  @type claim :: :first | :resumed | :held | :completed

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
  RETURNING state, claimant, claims
  """

  @doc "Claims the one-time effect `key` of `consumer` for `claimant`, for `lease_ms`."
  @spec claim(String.t(), key(), String.t(), pos_integer()) :: {:ok, claim()}
  def claim(consumer, key, claimant, lease_ms) do
    %{rows: [[state, holder, claims]]} =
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
      true -> {:ok, :resumed}
    end
  end

  @complete """
  UPDATE domain_events.one_time_effects SET state = 'completed', completed_at = now()
  WHERE consumer = $1 AND effect = $2 AND event_id = $3::uuid AND event_version = $4
    AND state = 'claimed'
  """

  @doc "Records the one-time effect `key` of `consumer` as done whole."
  @spec complete(String.t(), key()) :: :ok
  def complete(consumer, key) do
    Repo.query!(@complete, [
      consumer,
      key.effect,
      Ecto.UUID.dump!(key.event_id),
      key.event_version
    ])

    :ok
  end
end
