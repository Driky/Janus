defmodule Server.EventPlanning.Application.DeclineParticipation do
  @moduledoc """
  Declines the acting Person's participation in an event, Can't make it:
  they become Declined. It records `ParticipationDeclined` (see
  `Server.EventPlanning.Domain.Participation`).
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event to decline, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, Participation.t()} | {:error, term()}
  def run(events, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, event} <- events.fetch(EventId.new!(input.event_id)),
         do: decline(participations, event, acting_person_id)
  end

  defp decline(participations, event, person_id) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.decline_participation(event, person_id, current),
         :ok <- store(participations, current, participation, recorded),
         do: {:ok, participation}
  end

  # A Person already Declined records nothing, and nothing changes: no
  # write is needed.
  defp store(_participations, _current, _participation, []), do: :ok

  defp store(participations, nil, participation, recorded),
    do: participations.add(participation, recorded)

  defp store(participations, current, participation, recorded),
    do: participations.update(participation, current.status, recorded)

  defp current(participations, event_id, person_id) do
    case participations.fetch(event_id, person_id) do
      {:ok, participation} -> participation
      {:error, :not_found} -> nil
    end
  end
end
