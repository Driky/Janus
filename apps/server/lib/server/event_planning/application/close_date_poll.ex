defmodule Server.EventPlanning.Application.CloseDatePoll do
  @moduledoc """
  Closes an event's current date poll before its deadline, for one of the
  event's organizers, without picking a date. It records `DatePollClosed`
  with the reason `organizer`, in the transaction in which the repository
  freezes its tally to the ballots of the participants on the roster then.
  The event stays picking a date and waits for its organizers. The bot
  reads the domain event from the stream to draw the event's post. It
  answers the poll as `Server.EventPlanning.Application.GetDatePoll` reads
  it for the acting Person.

  Refused, recording nothing, in this order: an event the acting Person
  may not see, or an ID that is no EventId, is not found (`:not_found`), a
  draft being private to its organizers; then as the domain refuses it
  (`Server.EventPlanning.Domain.DatePoll.close_early/3`): a Person who
  does not organize the event (`:not_an_organizer`), a draft
  (`:not_published`) and an event on which no poll was ever opened
  (`:no_poll`). A poll closed already, by anything, or whose event no
  longer picks a date, is answered as it is, recording nothing.

  The repository stores the close only while the stored poll is still open
  and its event still picks a date, under the event row's lock: of two
  closes at once, or a close racing the deadline, a set date or a cancel,
  the second stores nothing, and the event's current poll is answered as
  stored, so a poll closes once, with one `DatePollClosed`.

  Only an organizer of the event closes its poll, so this context asks the
  Identity and Access context nothing, not even whether the acting Person
  exists, which the web layer checks.
  """

  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @typedoc "Why no poll was closed, nothing being recorded."
  @type error :: :not_found | DatePoll.close_early_error()

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), module(), input()) ::
          {:ok, DatePollView.t()} | {:error, error()}
  def run(events, polls, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, poll, recorded} <-
           DatePoll.close_early(event, current(polls, event_id), acting_person_id) do
      store(polls, poll, recorded)
      {:ok, view(polls, participations, event_id, acting_person_id)}
    end
  end

  # A poll answered as it is records nothing, and nothing changes. A close
  # the repository refuses records nothing either: the poll was closed, or
  # its event moved on, since it was read, so it is answered as stored, as
  # a retried click is. It is not decided again: the poll read again could
  # be another one, opened since, which the organizer did not ask to close.
  defp store(_polls, _poll, []), do: :ok

  defp store(polls, poll, recorded) do
    case polls.close(poll, recorded) do
      :ok -> :ok
      {:error, :not_open} -> :ok
    end
  end

  # The event's current poll, nil while none was ever opened on it.
  defp current(polls, event_id) do
    case polls.current(event_id) do
      {:ok, poll} -> poll
      {:error, :not_found} -> nil
    end
  end

  # The event's current poll as stored now, read as getDatePoll reads it. A
  # poll is never deleted, so the event still has it.
  defp view(polls, participations, event_id, person_id) do
    {:ok, poll} = polls.current(event_id)
    roster = Enum.map(participations.roster(event_id), & &1.person_id)
    DatePollView.of(poll, roster, person_id)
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
