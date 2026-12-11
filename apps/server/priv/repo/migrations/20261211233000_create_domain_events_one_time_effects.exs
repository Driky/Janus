defmodule Server.Repo.Migrations.CreateDomainEventsOneTimeEffects do
  use Ecto.Migration

  # The one-time effects the outbox's durable consumers claim and complete
  # (see Server.DomainEvents.OneTimeEffects): for each consumer, each
  # effect it names (the bot's confirm request is "confirm_request") and
  # each domain event it is the effect of, named by its Event and Event
  # version, whether a run claimed it (state claimed, held by claimant
  # until lease_expires_at) or did it whole (state completed). It lives in
  # the outbox's schema with the consumers' checkpoints: it is a
  # consumer's bookkeeping of what it did with a domain event, not a fact
  # of the Event. A record goes once its domain event's outbox row is gone
  # (Server.DomainEvents.Retention), since no consumer can be handed that
  # domain event again.
  def up do
    execute """
    CREATE TABLE domain_events.one_time_effects (
      consumer text NOT NULL,
      effect text NOT NULL,
      event_id uuid NOT NULL,
      event_version bigint NOT NULL CHECK (event_version >= 1),
      state text NOT NULL CHECK (state IN ('claimed', 'completed')),
      claimant text NOT NULL,
      claims integer NOT NULL CHECK (claims >= 1),
      first_claimed_at timestamptz NOT NULL,
      claimed_at timestamptz NOT NULL,
      lease_expires_at timestamptz NOT NULL,
      completed_at timestamptz,
      CHECK ((state = 'completed') = (completed_at IS NOT NULL)),
      PRIMARY KEY (consumer, effect, event_id, event_version)
    )
    """
  end

  def down do
    execute "DROP TABLE domain_events.one_time_effects"
  end
end
