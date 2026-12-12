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
  # Deploy rule: setting the date (EventScheduled), rescheduling
  # (EventRescheduled) and this migration reach production in one deploy,
  # and no commit between them is ever deployed. The bot drops a pending
  # EventScheduled for an event whose number is null as superseded, asking
  # nobody, so a server that recorded EventScheduled without writing the
  # number would leave its confirm requests unasked; with the three in one
  # deploy no EventScheduled is ever recorded without it, which is why
  # nothing is backfilled.
  #
  # Whether a change after publishing set that moment: true once an
  # EventScheduled, or an EventRescheduled that moved the moment, set it,
  # written in the same statement as the number; false while publishing
  # set it, or while no date is fixed. A button with no number is current
  # only while it is false: a post drawn again for a date set or moved is
  # drawn by a bot that numbers its buttons, so a button with none was
  # drawn for an older date. False for every event stored before it, the
  # default, which is right: neither a date set nor a reschedule was ever
  # deployed before it, so publishing set every date stored. A server
  # older than it publishes only, and leaves the default the same way.
  #
  # The checks hold what the writes guarantee: a version the event has
  # reached, on an event with a schedule, and a date changed since
  # publishing only on a numbered schedule. Reverting it drops the
  # columns, and with them which domain event set each date, so the bot
  # rolls back first (see the server README, Rolling back past the number
  # of the date).
  def change do
    alter table(:events, prefix: "event_planning") do
      add :schedule_event_version, :bigint
      add :date_changed_since_publishing, :boolean, null: false, default: false
    end

    create constraint(:events, :schedule_event_version_reached_on_a_schedule,
             prefix: "event_planning",
             check:
               "schedule_event_version IS NULL OR " <>
                 "(schedule_event_version BETWEEN 1 AND version AND starts_at IS NOT NULL)"
           )

    create constraint(:events, :date_changed_since_publishing_on_a_numbered_schedule,
             prefix: "event_planning",
             check: "NOT date_changed_since_publishing OR schedule_event_version IS NOT NULL"
           )
  end
end
