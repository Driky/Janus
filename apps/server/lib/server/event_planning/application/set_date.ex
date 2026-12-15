defmodule Server.EventPlanning.Application.SetDate do
  @moduledoc """
  Sets the date of an event, for one of its organizers, fixing it for
  good: the event becomes scheduled with the schedule they state (see
  `Server.EventPlanning.Application.StatedSchedule`), whatever tentative
  date it had. It records `EventScheduled` in the same transaction, which
  the bot reads from the domain event stream to draw the event's post and
  ask everyone interested to confirm.

  A schedule that breaks a rule is refused first, naming the field
  (`{:invalid, [:schedule, field], message}`), whatever the event: a start
  the calendar does not have, a time zone the server does not know, a
  duration out of bounds, a start the zone's clocks skip, or one before
  `now`, the instant of the command, as Publish refuses a draft's. Then
  the set is refused, recording nothing, in this order: an event the
  acting Person may not see is not found (`:not_found`), a draft being
  private to its organizers; a Person who does not organize the event is
  refused (`:not_an_organizer`), whatever their role in its Discord
  server; then a draft (`:not_published`), which gets its date by being
  drafted with it; a scheduled event (`:already_scheduled`), whose date
  moves by a reschedule; an event that took place, is settling up or done
  (`:already_took_place`); and a cancelled event (`:already_cancelled`).

  Only an organizer of the event sets its date, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  An event picking a date has a date poll: while it is open, the set date
  closes it, whether the date set is one of its options or not, and
  `DatePollClosed`, reason `set_date`, is recorded before `EventScheduled`
  in the same transaction, in which the repository freezes its tally to the
  ballots of the participants on the roster then. No `DateChosen` is
  recorded. A poll closed already stays as it is.

  The repository stores the date only while what it was decided on still
  holds, under the event row's lock, which also raises the Event version:
  the stored event takes a date, gauging interest or picking a date, and
  its poll is as it was read. Another set date, a cancel, a close of the
  poll, an opening of one or any other write committed between the read and
  the write refuses it, rather than being overwritten, and the set is
  decided again from what is stored: refused as one made after it would be
  (`:already_scheduled`, `:already_cancelled`, ...), or stored, closing the
  poll only if it is open. So two set dates at once record one
  `EventScheduled`, a set date racing the poll's deadline records one
  `DatePollClosed`, and a retried submission of one that succeeded is
  refused as scheduled already. The decision is made again as often as the
  write loses, with no cap, as for rescheduling: each round follows a
  change another request committed.
  """

  alias Server.EventPlanning.Application.StatedSchedule
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event, the acting Person and the schedule they state."
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          schedule: StatedSchedule.t()
        }

  @typedoc "Why a set was refused."
  @type error ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`, at `now`, the current
  instant.
  """
  @spec run(module(), module(), input(), DateTime.t()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, polls, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, schedule} <- StatedSchedule.parse(input.schedule, now),
         {:ok, event_id} <- event_id(input.event_id),
         do: set(events, polls, event_id, schedule, acting_person_id)
  end

  # Decided again from what is stored when the store refuses the set (see
  # the moduledoc for why this ends). Events are never deleted, so it is
  # found again.
  defp set(events, polls, event_id, schedule, acting_person_id) do
    with {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, scheduled, recorded} <- Event.set_date(event, schedule, acting_person_id) do
      {closed_poll, closes} = DatePoll.close_with_event(current(polls, event_id), :set_date)

      case events.set_date(scheduled, closed_poll, closes ++ recorded) do
        {:ok, stored} -> {:ok, stored}
        {:error, :changed_since_read} -> set(events, polls, event_id, schedule, acting_person_id)
      end
    end
  end

  # The event's current poll, nil while none was ever opened on it.
  defp current(polls, event_id) do
    case polls.current(event_id) do
      {:ok, poll} -> poll
      {:error, :not_found} -> nil
    end
  end

  # A draft the Person does not organize answers as a missing event would:
  # telling them apart would reveal it.
  defp may_see(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end
end
