defmodule Server.EventPlanning.Application.VoteOnDatePoll do
  @moduledoc """
  Casts the acting Person's ballot in an event's current date poll: one
  answer, yes, if needed or no, for every date option of the poll. A poll
  holds one ballot per Person, replaced whole by each vote: the first
  records `AvailabilitySubmitted`, a different one `AvailabilityChanged`,
  in the same transaction, and the same answers again record nothing.
  The bot reads either from the domain event stream to redraw the tally.
  It answers the poll as `Server.EventPlanning.Application.GetDatePoll`
  reads it for the acting Person, their ballot included.

  Refused, recording nothing, in this order
  (`Server.EventPlanning.Domain.DatePoll.vote/5`): an event the acting
  Person may not see, or an ID that is no EventId, is not found
  (`:not_found`), a draft being private to its organizers; a draft its
  organizer sees (`:not_published`); an event that took place, is
  settling up, done or cancelled (`:no_longer_open`); no poll ever
  opened on the event (`:no_poll`); its current poll closed, or the
  event no longer picking a date (`:poll_closed`); a Person not on the
  roster, with no participation, Declined or Withdrawn
  (`:not_on_roster`); then a ballot that is not one answer for every
  date option of the poll, each exactly once, naming the field at fault
  (`{:invalid, field_path, message}`).

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case.

  The vote is decided on the event, the poll, the Person's participation
  and their ballot as read, and stored only while those still hold,
  under the event row's lock (`c:Server.EventPlanning.Domain.DatePollRepository.cast/4`):
  a close, a set date, a cancel, a change of the Person's participation
  or another vote of theirs committed in between makes the write store
  nothing, and the vote is decided again from what is stored, as it
  would have been had it come after them. As for a change of a
  participation, this goes round with no cap, and only while other
  requests keep committing changes the vote depends on, each round
  following one of them.
  """

  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc """
  The event, the acting Person and their ballot: each date option's ID,
  as sent, with its answer.
  """
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          answers: [%{option_id: String.t(), answer: Ballot.answer()}]
        }

  @typedoc "Why the vote was not taken, nothing being recorded."
  @type error :: :not_found | DatePoll.vote_error()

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
         do: vote(events, polls, participations, event_id, acting_person_id, input.answers)
  end

  defp vote(events, polls, participations, event_id, person_id, answers) do
    with {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, person_id),
         poll = current(polls, event_id),
         participation = participation(participations, event_id, person_id),
         {:ok, ballot, recorded} <- DatePoll.vote(event, poll, participation, person_id, answers) do
      case store(polls, poll, ballot, recorded) do
        :ok -> {:ok, view(polls, participations, event_id, person_id)}
        :stale -> vote(events, polls, participations, event_id, person_id, answers)
      end
    end
  end

  # The same answers again record nothing, and nothing changes.
  defp store(_polls, _poll, _ballot, []), do: :ok

  defp store(polls, poll, ballot, recorded) do
    case polls.cast(poll, ballot, DatePoll.own_ballot(poll, ballot.person_id), recorded) do
      :ok -> :ok
      {:error, :stale} -> :stale
    end
  end

  # The poll as stored once the vote is, read as getDatePoll reads it. A
  # poll is never deleted, so the event still has it.
  defp view(polls, participations, event_id, person_id) do
    {:ok, poll} = polls.current(event_id)
    roster = Enum.map(participations.roster(event_id), & &1.person_id)
    DatePollView.of(poll, roster, person_id)
  end

  defp current(polls, event_id) do
    case polls.current(event_id) do
      {:ok, poll} -> poll
      {:error, :not_found} -> nil
    end
  end

  defp participation(participations, event_id, person_id) do
    case participations.fetch(event_id, person_id) do
      {:ok, participation} -> participation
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
