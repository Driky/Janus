defmodule Server.Repo.Migrations.CreateEventPlanningDatePollBallots do
  use Ecto.Migration

  # The ballots of a date poll, one per Person who voted in it, and their
  # answers, one per date option of the poll. A vote replaces a ballot
  # whole: its answers are updated in place, every ballot answering every
  # date option of its poll, and the instant the Person first voted is
  # kept, the poll listing its ballots in the order they were first cast.
  #
  # The Person is another context's, so the PersonId is not a foreign
  # key, as on a participation. An answer's date option must be one of
  # the ballot's poll, which the foreign key over the poll and the option
  # holds, against the unique index of the options by poll and ID.
  def change do
    create table(:date_poll_ballots, prefix: "event_planning", primary_key: false) do
      add :date_poll_id,
          references(:date_polls, type: :uuid, prefix: "event_planning", on_delete: :restrict),
          primary_key: true

      add :person_id, :uuid, primary_key: true
      add :first_cast_at, :timestamptz, null: false

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:date_poll_options, [:date_poll_id, :id], prefix: "event_planning")

    create table(:date_poll_answers, prefix: "event_planning", primary_key: false) do
      add :date_poll_id, :uuid, primary_key: true

      add :person_id,
          references(:date_poll_ballots,
            column: :person_id,
            type: :uuid,
            prefix: "event_planning",
            with: [date_poll_id: :date_poll_id],
            on_delete: :restrict
          ),
          primary_key: true

      add :option_id,
          references(:date_poll_options,
            column: :id,
            type: :uuid,
            prefix: "event_planning",
            with: [date_poll_id: :date_poll_id],
            on_delete: :restrict
          ),
          primary_key: true

      add :answer, :text, null: false
    end

    create constraint(:date_poll_answers, :answer_is_yes_if_needed_or_no,
             prefix: "event_planning",
             check: "answer IN ('yes', 'if_needed', 'no')"
           )
  end
end
