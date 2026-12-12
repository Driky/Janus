defmodule Server.EventPlanning.Application.GetRoster do
  @moduledoc """
  Reads the roster of an event for a reader acting for no Person, such as
  the bot's domain event handlers, which act for nobody: the
  participations of the participants on it, Interested and Going, in the
  order they joined it (see
  `c:Server.EventPlanning.Domain.ParticipationRepository.roster/1`), as
  the personal event view lists it. The event is found as
  `Server.EventPlanning.Application.GetEvent` finds it for such a reader:
  published events only, a draft being answered as a missing event
  (`:not_found`).
  """

  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Domain.Participation

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`, for the
  event `event_id`.
  """
  @spec run(module(), module(), String.t()) :: {:ok, [Participation.t()]} | {:error, :not_found}
  def run(events, participations, event_id) do
    with {:ok, event} <- GetEvent.run(events, %{event_id: event_id, acting_person_id: nil}) do
      {:ok, participations.roster(event.id)}
    end
  end
end
