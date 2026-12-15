defmodule Server.EventPlanning.Application.OpenDatePoll do
  # How many times one opening is decided. A round lost to another opening
  # ends with the next one, as a rule; a few more cost nothing.
  @attempts 5

  @moduledoc """
  Opens a date poll on an event, for one of its organizers: the poll they
  state (see `Server.EventPlanning.Application.StatedDatePoll`) is the
  event's current poll from then on, and the event picks a date, with no
  schedule any more, whatever tentative date it had. It records
  `DatePollOpened` in the same transaction, which the bot reads from the
  domain event stream to draw the event's post with the date options and
  the deadline.

  A poll that breaks a rule is refused first, naming the field
  (`{:invalid, field_path, message}`), whatever the event: a time zone
  the server does not know, a duration out of bounds, a date option or a
  deadline the calendar does not have or the zone's clocks skip, fewer
  than 2 or more than 25 date options, a date option before `now`, the
  instant of the command, or repeating an earlier one, a deadline before
  `now` or not before the earliest date option. Then the opening is
  refused, recording nothing, in this order: an event the acting Person
  may not see is not found (`:not_found`), a draft being private to its
  organizers; a Person who does not organize the event is refused
  (`:not_an_organizer`), whatever their role in its Discord server; then
  a draft (`:not_published`); a scheduled event (`:already_scheduled`);
  an event that took place, is settling up or done
  (`:already_took_place`); a cancelled event (`:already_cancelled`); and
  an event whose current poll is still open (`:poll_already_open`).

  Only an organizer of the event opens a poll, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.

  The repository stores the poll only while the stored event still takes
  one, gauging interest or picking a date with no poll open, under the
  event row's lock: another opening, a set date, a cancel or any other
  write that moved the event on between the read of the event and the
  write refuses the opening, as one made after it would be
  (`:poll_already_open`, `:already_scheduled`, ...), rather than
  overwriting what it changed. So two openings at once record one
  `DatePollOpened`.

  The event's current poll is the one with the last ID, and an opening
  takes its poll's ID before the lock. When a poll stored meanwhile has a
  later one, the repository refuses the opening, which is decided again
  with a new ID, so the poll opened is always the current one. It is
  decided #{@attempts} times at most, then given up, recording nothing
  (`:overtaken`): unlike a set date's, a new round need not follow another
  request's change, since the IDs of a clock behind the one that made the
  last poll's, another server's or this one's before it stepped back, keep
  coming before it until that clock has caught up.
  """

  alias Server.EventPlanning.Application.StatedDatePoll
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event, the acting Person and the poll they state."
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          poll: StatedDatePoll.t()
        }

  @typedoc "Why no poll was opened."
  @type error ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :poll_already_open
          | :overtaken
          | StatedDatePoll.invalid()

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`, at `now`, the current
  instant.
  """
  @spec run(module(), module(), input(), DateTime.t()) ::
          {:ok, DatePoll.t()} | {:error, error()}
  def run(events, polls, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, stated} <- StatedDatePoll.parse(input.poll, now),
         {:ok, event_id} <- event_id(input.event_id),
         do: open(events, polls, event_id, stated, acting_person_id, now, @attempts)
  end

  defp open(_events, _polls, _event_id, _stated, _acting_person_id, _now, 0),
    do: {:error, :overtaken}

  defp open(events, polls, event_id, stated, acting_person_id, now, attempts) do
    with {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         poll = poll(polls, event_id, stated, now),
         {:ok, picking, recorded} <-
           Event.open_date_poll(event, poll, acting_person_id, current(polls, event_id)) do
      case polls.open(picking, poll, recorded) do
        {:ok, stored} ->
          {:ok, stored}

        {:error, :not_openable} ->
          as_it_is(events, polls, poll, acting_person_id)

        {:error, :overtaken} ->
          open(events, polls, event_id, stated, acting_person_id, now, attempts - 1)
      end
    end
  end

  # The poll was checked as stated, so the domain opens it.
  defp poll(polls, event_id, stated, now) do
    {:ok, poll} =
      DatePoll.open(
        %{
          id: polls.next_id(),
          event_id: event_id,
          options:
            Enum.map(stated.starts, &%DateOption{id: polls.next_option_id(), starts_at: &1}),
          duration: stated.duration,
          time_zone: stated.time_zone,
          deadline_at: stated.deadline_at,
          bump_every_day: stated.bump_every_day,
          auto_accept: stated.auto_accept
        },
        now
      )

    poll
  end

  # The event's current poll, nil while none was ever opened on it.
  defp current(polls, event_id) do
    case polls.current(event_id) do
      {:ok, current} -> current
      {:error, :not_found} -> nil
    end
  end

  # Another opening, a set date, a cancel or any other write that moved
  # the event on committed between the read above and the write: read
  # again, the opening is refused as the event and its current poll now
  # say. When the domain takes it all the same, the event takes a poll, so
  # what the store met was an open one: closed since, or left open by an
  # older server behind the event's current poll
  # (`c:Server.EventPlanning.Domain.DatePollRepository.open_on/1`). The
  # opening is refused for it, never tried again: the organizer sees what
  # the other opening made first. Events are never deleted, so it is found;
  # a repository that answered it missing would find no event to open a
  # poll on either.
  defp as_it_is(events, polls, poll, acting_person_id) do
    case events.fetch(poll.event_id) do
      {:ok, event} ->
        current = current(polls, poll.event_id)

        case Event.open_date_poll(event, poll, acting_person_id, current) do
          {:error, reason} -> {:error, reason}
          {:ok, _picking, _recorded} -> {:error, :poll_already_open}
        end

      {:error, :not_found} ->
        {:error, :not_found}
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
