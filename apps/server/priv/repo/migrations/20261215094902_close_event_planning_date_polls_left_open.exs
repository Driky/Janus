defmodule Server.Repo.Migrations.CloseEventPlanningDatePollsLeftOpen do
  use Ecto.Migration

  # Closes the date polls a set date or a cancel left open, as a server
  # older than this release does: no poll is open on an event that no
  # longer picks a date (ADR 0064). What ended the vote first is why the
  # poll closed: the set date, which the event keeps (date_set), even
  # cancelled since, else the cancel.
  #
  # Closing freezes which ballots the tally counts. The roster as the set
  # date or the cancel found it was not stored: as it is now is the nearest
  # known. One statement does both, so a poll the older server leaves open
  # while this runs is closed and frozen whole, or not at all.
  #
  # It records no DatePollClosed: that domain event comes before the
  # EventScheduled or the EventCancelled, in their transaction, and one
  # recorded now would say the poll closed after them. The bot would only
  # draw again a post that shows the event scheduled or cancelled already.
  #
  # The older server still serves while this runs, and after a rollback, so
  # it can leave a poll open after it: the server README, Rolling back past
  # the close by a set date or a cancel, says how to run the statement
  # again.
  def up do
    execute """
    WITH closed AS (
      UPDATE event_planning.date_polls AS poll
      SET status = 'closed',
          closed_reason = CASE
            WHEN event.status = 'cancelled' AND NOT event.date_set THEN 'cancel'
            ELSE 'set_date'
          END,
          updated_at = now()
      FROM event_planning.events AS event
      WHERE event.id = poll.event_id
        AND poll.status = 'open'
        AND event.status <> 'picking_a_date'
      RETURNING poll.id, poll.event_id
    )
    UPDATE event_planning.date_poll_ballots AS ballot
    SET counted = EXISTS (
      SELECT 1 FROM event_planning.participations AS participation
      WHERE participation.event_id = closed.event_id
        AND participation.person_id = ballot.person_id
        AND participation.status IN ('interested', 'going')
    )
    FROM closed
    WHERE ballot.date_poll_id = closed.id
    """
  end

  # A closed poll stays closed: an older server refuses votes in it, and
  # reads it as it does one closed by its deadline.
  def down, do: :ok
end
