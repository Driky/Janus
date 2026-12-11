defmodule Server.EventPlanning.Application.GetPersonalEventView do
  @moduledoc """
  Reads the personal event view of the acting Person: the event as they
  may see it, their own participation in it, nil while they have none,
  and its roster, the participations of the participants on it, in the
  order they joined the event (see
  `c:Server.EventPlanning.Domain.ParticipationRepository.roster/1`).
  The roster decides the Person's participation, so the two always
  agree: a Person on it gets theirs from it, and one off it only one
  read apart that keeps them off it.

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
      roster = participations.roster(event.id)

      {:ok,
       %{
         event: event,
         participation:
           participation(participations, event, roster, PersonId.new!(acting_person_id)),
         roster: roster
       }}
    end
  end

  # The two reads share no transaction, so a participation stored between
  # them would show the Person on the roster yet with none, or the other
  # way. The roster decides: a Person on it gets their participation from
  # it, and one off it only a participation that keeps them off it, a
  # Declined one, read apart. One read apart that would put them on it
  # was stored after the roster was read: they get none, and the next
  # view shows it.
  defp participation(participations, event, roster, person_id) do
    case Enum.find(roster, &(&1.person_id == person_id)) do
      %Participation{} = participation -> participation
      nil -> participation_off_roster(participations, event, person_id)
    end
  end

  defp participation_off_roster(participations, event, person_id) do
    case participations.fetch(event.id, person_id) do
      {:ok, participation} ->
        if Participation.on_roster?(participation), do: nil, else: participation

      {:error, :not_found} ->
        nil
    end
  end
end
