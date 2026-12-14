defmodule Server.Repo.Migrations.CreateEventPlanningDatePolls do
  use Ecto.Migration

  # The date poll aggregate: a poll opened on an event, and its date
  # options. An event holds several polls over time, one open at most,
  # which the partial unique index holds whatever writes the rows: of two
  # openings racing, the second insert finds the open poll and stores
  # nothing. The current poll of an event is the one opened last, the
  # highest ID, a UUIDv7 the server generates when it opens the poll,
  # which the index of the polls by event and ID serves.
  #
  # The poll keeps the duration and the time zone its date options share,
  # as an event's schedule does, its deadline and its bump setting; none
  # is changed once it is opened. Why it closed and the date option
  # chosen are null while it is open; the stories that close a poll and
  # pick from it write them. Instants are stored in UTC, in whole
  # seconds, as an event's start is.
  #
  # A date option is a candidate start, distinct within its poll. Its ID
  # is a UUIDv7 the server generates too: a ballot answers it, and a pick
  # names it.
  def change do
    create table(:date_polls, prefix: "event_planning", primary_key: false) do
      add :id, :uuid, primary_key: true

      add :event_id,
          references(:events, type: :uuid, prefix: "event_planning", on_delete: :restrict),
          null: false

      add :status, :text, null: false
      add :closed_reason, :text
      add :opened_at, :timestamptz, null: false
      add :deadline_at, :timestamptz, null: false
      add :duration_minutes, :integer, null: false
      add :time_zone, :text, null: false
      add :bump_every_day, :boolean, null: false
      add :chosen_option_id, :uuid

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:date_polls, :status_is_open_or_closed,
             prefix: "event_planning",
             check: "status IN ('open', 'closed')"
           )

    create constraint(:date_polls, :closed_reason_exactly_once_closed,
             prefix: "event_planning",
             check: """
             (status = 'open' AND closed_reason IS NULL)
             OR (status = 'closed'
                 AND closed_reason IN ('deadline', 'organizer', 'pick', 'set_date', 'cancel'))
             """
           )

    create constraint(:date_polls, :duration_is_in_bounds,
             prefix: "event_planning",
             check: "duration_minutes BETWEEN 1 AND 43200"
           )

    create constraint(:date_polls, :instants_in_whole_seconds,
             prefix: "event_planning",
             check: """
             opened_at = date_trunc('second', opened_at, 'UTC')
             AND deadline_at = date_trunc('second', deadline_at, 'UTC')
             """
           )

    create unique_index(:date_polls, [:event_id],
             prefix: "event_planning",
             name: :date_polls_one_open_per_event_index,
             where: "status = 'open'"
           )

    create index(:date_polls, [:event_id, :id], prefix: "event_planning")

    create table(:date_poll_options, prefix: "event_planning", primary_key: false) do
      add :id, :uuid, primary_key: true

      add :date_poll_id,
          references(:date_polls, type: :uuid, prefix: "event_planning", on_delete: :restrict),
          null: false

      add :starts_at, :timestamptz, null: false
    end

    create constraint(:date_poll_options, :starts_at_in_whole_seconds,
             prefix: "event_planning",
             check: "starts_at = date_trunc('second', starts_at, 'UTC')"
           )

    create unique_index(:date_poll_options, [:date_poll_id, :starts_at], prefix: "event_planning")
  end
end
