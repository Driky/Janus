defmodule Server.EventPlanning.Application.GetPersonalEventView do
  @moduledoc """
  Reads the personal event view of the acting Person: the event as they
  may see it, their own participation in it, nil while they have none,
  and its roster, the participations of the participants on it, in the
  order they joined the event (see
  `c:Server.EventPlanning.Domain.ParticipationRepository.roster/1`).

  The event is found as `Server.EventPlanning.Application.GetEvent`
  finds it, for a Person: a draft only its organizers see, anyone else
  being answered as for a missing event (`:not_found`).

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.
  """

  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event to read, and the acting Person, whom the view is for."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @typedoc """
  The event, the acting Person's participation in it, nil while they have
  none, and its roster, in the order its participants joined the event.
  """
  @type view :: %{
          event: Event.t(),
          participation: Participation.t() | nil,
          roster: [Participation.t()]
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, view()} | {:error, :not_found}
  def run(events, participations, %{acting_person_id: acting_person_id} = input) do
    with {:ok, event} <- GetEvent.run(events, input) do
      {:ok,
       %{
         event: event,
         participation: participation(participations, event, PersonId.new!(acting_person_id)),
         roster: participations.roster(event.id)
       }}
    end
  end

  defp participation(participations, event, person_id) do
    case participations.fetch(event.id, person_id) do
      {:ok, participation} -> participation
      {:error, :not_found} -> nil
    end
  end
end
