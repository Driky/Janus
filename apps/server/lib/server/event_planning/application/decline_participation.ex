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
         {:ok, participation, recorded} <-
           Participation.decline_participation(event, acting_person_id, nil),
         :ok <- participations.add(participation, recorded) do
      {:ok, participation}
    end
  end
end
