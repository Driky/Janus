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
  @type claim :: :first | :held

  @claim """
  INSERT INTO domain_events.one_time_effects AS effect
    (consumer, effect, event_id, event_version, state, claimant, claims, first_claimed_at,
     claimed_at, lease_expires_at)
  VALUES ($1, $2, $3::uuid, $4, 'claimed', $5, 1, now(), now(),
    now() + $6 * interval '1 millisecond')
  ON CONFLICT (consumer, effect, event_id, event_version) DO UPDATE SET claims = effect.claims
  RETURNING claimant
  """

  @doc "Claims the one-time effect `key` of `consumer` for `claimant`, for `lease_ms`."
  @spec claim(String.t(), key(), String.t(), pos_integer()) :: {:ok, claim()}
  def claim(consumer, key, claimant, lease_ms) do
    %{rows: [[holder]]} =
      Repo.query!(@claim, [
        consumer,
        key.effect,
        Ecto.UUID.dump!(key.event_id),
        key.event_version,
        claimant,
        lease_ms
      ])

    if holder == claimant, do: {:ok, :first}, else: {:ok, :held}
  end
end
