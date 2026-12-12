defmodule Server.Repo.Migrations.AddScheduleEventVersionToEventPlanningEvents do
  use Ecto.Migration

  # The Event version of the domain event that set the moment an event is
  # scheduled for, the one people confirm Going for: the EventPublished of
  # a fixed date, the EventScheduled of a date set, or the EventRescheduled
  # of a reschedule that moved it. The command that records that domain
  # event writes it in the statement that advances the Event version,
  # under the row's lock. The bot asks to confirm only for the domain event
  # it names, and the buttons it draws for a scheduled event carry it, so
  # a click on a button drawn for another date records nothing.
  #
  # Null for every event stored before it, with no backfill: EventScheduled
  # and EventRescheduled come with the same release, so no confirm request
  # can be waiting for an event stored before it, and a null never equals
  # the Event version of a request, so nothing is asked for one. Such an
  # event's buttons carry no version, and are answered as the buttons
  # posted before it are, until its date is set or moved. A server older
  # than it never writes it: a fixed date it publishes during a rolling
  # deploy is left null the same way.
  #
  # The check holds what the writes guarantee: a version the event has
  # reached, on an event with a schedule. Reverting it drops the column,
  # and with it which domain event set each date: a bot of this release
  # then asks nobody, and refuses every button that carries a version, so
  # the bot rolls back with it.
  def change do
    alter table(:events, prefix: "event_planning") do
      add :schedule_event_version, :bigint
    end

    create constraint(:events, :schedule_event_version_reached_on_a_schedule,
             prefix: "event_planning",
             check:
               "schedule_event_version IS NULL OR " <>
                 "(schedule_event_version BETWEEN 1 AND version AND starts_at IS NOT NULL)"
           )
  end
end
