defmodule Server.Repo.Migrations.CreateEventPlanningEvents do
  use Ecto.Migration

  # The Event Planning context keeps its tables in a Postgres schema of its
  # own, one schema per module (see Architecture in docs/design.md).
  def up do
    execute "CREATE SCHEMA event_planning"

    # The ID is a UUIDv7 the server generates before it stores the event,
    # never one Postgres makes up. Organizers are PersonIds of the Identity
    # context, which owns Persons: no foreign key crosses into its schema.
    # The schedule is stored as the start's UTC instant, the IANA zone it is
    # stated in and the duration; all three are null while the event has no
    # start yet (a call for interest, a date poll), never some of them.
    create table(:events, prefix: "event_planning", primary_key: false) do
      add :id, :uuid, primary_key: true
      add :discord_server_id, :text, null: false
      add :status, :text, null: false
      add :title, :text, null: false
      add :description, :text, null: false
      add :starts_at, :utc_datetime
      add :time_zone, :text
      add :duration_minutes, :integer
      add :organizer_ids, {:array, :uuid}, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:events, :discord_server_id_is_a_snowflake,
             prefix: "event_planning",
             check: """
             CASE WHEN discord_server_id ~ '^[1-9][0-9]{0,19}$'
               THEN discord_server_id::numeric <= 18446744073709551615
               ELSE false
             END
             """
           )

    create constraint(:events, :status_is_in_the_lifecycle,
             prefix: "event_planning",
             check: """
             status IN ('draft', 'gauging_interest', 'picking_a_date', 'scheduled',
                        'took_place', 'settling_up', 'done', 'cancelled')
             """
           )

    create constraint(:events, :schedule_is_whole_or_absent,
             prefix: "event_planning",
             check: """
             (starts_at IS NULL AND time_zone IS NULL AND duration_minutes IS NULL)
             OR (starts_at IS NOT NULL AND time_zone IS NOT NULL
                 AND duration_minutes BETWEEN 1 AND 43200)
             """
           )

    create constraint(:events, :has_an_organizer,
             prefix: "event_planning",
             check: "cardinality(organizer_ids) >= 1"
           )

    # The most recent event of a Discord server, whose zone prefills the
    # form of the next one.
    create index(:events, [:discord_server_id, :inserted_at], prefix: "event_planning")

    # One row per draft request, kept for good under the key the acting
    # Person's client gave it, so a retry drafts once. The key is unique per
    # acting Person, which decides a race between two requests with one key:
    # the second insert skips its row and that request answers as a retry.
    # It keeps what was asked, as asked, to tell a retry from another
    # request that reuses the key.
    create table(:draft_requests, prefix: "event_planning", primary_key: false) do
      add :acting_person_id, :uuid, primary_key: true
      add :idempotency_key, :text, primary_key: true

      add :event_id,
          references(:events, type: :uuid, prefix: "event_planning", on_delete: :restrict),
          null: false

      add :discord_server_id, :text, null: false
      add :title, :text, null: false
      add :description, :text, null: false
      add :starts_at, :utc_datetime, null: false
      add :time_zone, :text, null: false
      add :duration_minutes, :integer, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:draft_requests, [:event_id], prefix: "event_planning")
  end

  def down do
    drop table(:draft_requests, prefix: "event_planning")
    drop table(:events, prefix: "event_planning")
    execute "DROP SCHEMA event_planning"
  end
end
