defmodule Server.EventPlanning.Application.GetDatePoll do
  @moduledoc """
  Reads an event's current date poll, the one opened last, open or
  closed, as a reader may see its event: a Person, or nobody, for a
  reader acting for no Person, such as the bot's domain event handlers.
  The event is found as `Server.EventPlanning.Application.GetEvent` finds
  it: a draft the reader may not see is answered as a missing event
  (`:event_not_found`), which is told apart from an event the reader may
  see on which no poll was ever opened (`:no_poll`).

  The poll comes with its ballots, every one public to whoever may see
  the event, its tally, counting the ballots of the participants on the
  event's roster, and the reader's own ballot
  (`Server.EventPlanning.Application.DatePollView`).

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case.
  """

  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Domain.PersonId

  @type input :: %{event_id: String.t(), acting_person_id: String.t() | nil}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, `polls`, one of
  `Server.EventPlanning.Domain.DatePollRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), module(), input()) ::
          {:ok, DatePollView.t()} | {:error, :event_not_found | :no_poll}
  def run(events, polls, participations, input) do
    case GetEvent.run(events, input) do
      {:ok, event} -> current(polls, participations, event.id, reader(input.acting_person_id))
      {:error, :not_found} -> {:error, :event_not_found}
    end
  end

  defp current(polls, participations, event_id, reader) do
    case polls.current(event_id) do
      {:ok, poll} ->
        roster = Enum.map(participations.roster(event_id), & &1.person_id)
        {:ok, DatePollView.of(poll, roster, reader)}

      {:error, :not_found} ->
        {:error, :no_poll}
    end
  end

  defp reader(nil), do: nil
  defp reader(acting_person_id), do: PersonId.new!(acting_person_id)
end
