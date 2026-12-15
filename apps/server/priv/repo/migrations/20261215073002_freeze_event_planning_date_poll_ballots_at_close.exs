defmodule Server.Repo.Migrations.FreezeEventPlanningDatePollBallotsAtClose do
  use Ecto.Migration

  # Whether the tally of a closed poll counts a ballot: closing the poll
  # writes it on every ballot of it, from the roster as it is then, in the
  # transaction that closes it, and no change to the roster afterwards
  # changes it. Null while the poll is open, the tally then counting the
  # roster as it is read.
  #
  # Before this release nothing closed a poll, so no ballot should need
  # the update. It gives one to the ballots of a poll closed all the same,
  # as after a rollback that dropped the column: the roster as it is now is
  # the nearest known to what it was.
  #
  # The open polls by deadline, then ID: the scheduler's poll deadline job
  # reads those whose deadline has passed, the one that passed first
  # first, a batch at a time. The status is the literal of the predicate,
  # as the repository's query names it.
  def up do
    alter table(:date_poll_ballots, prefix: "event_planning") do
      add :counted, :boolean
    end

    flush()

    execute """
    UPDATE event_planning.date_poll_ballots AS ballot
    SET counted = EXISTS (
      SELECT 1 FROM event_planning.participations AS participation
      WHERE participation.event_id = poll.event_id
        AND participation.person_id = ballot.person_id
        AND participation.status IN ('interested', 'going')
    )
    FROM event_planning.date_polls AS poll
    WHERE poll.id = ballot.date_poll_id AND poll.status = 'closed'
    """

    create index(:date_polls, [:deadline_at, :id],
             prefix: "event_planning",
             name: :date_polls_open_by_deadline_index,
             where: "status = 'open'"
           )
  end

  def down do
    drop index(:date_polls, [:deadline_at, :id],
           prefix: "event_planning",
           name: :date_polls_open_by_deadline_index
         )

    alter table(:date_poll_ballots, prefix: "event_planning") do
      remove :counted
    end
  end
end
