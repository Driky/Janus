defmodule Server.EventPlanning.ParticipationFetchedBeforeInterest do
  @moduledoc """
  A stand-in for `Server.EventPlanning.Domain.ParticipationRepository`
  whose `fetch/2` finds no participation, as one that ran before an
  Interested click committed would, while every other read and write is
  Postgres's (`EctoParticipationRepository`): the roster read after that
  commit lists the Person a moment earlier found without one.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.ParticipationRepository

  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @impl true
  def of_person(person_id, event_ids),
    do: EctoParticipationRepository.of_person(person_id, event_ids)

  @impl true
  def fetch(_event_id, _person_id), do: {:error, :not_found}

  @impl true
  defdelegate roster(event_id), to: EctoParticipationRepository

  @impl true
  defdelegate count_by_status(event_id), to: EctoParticipationRepository

  @impl true
  defdelegate add(participation, events, options), to: EctoParticipationRepository

  @impl true
  defdelegate update(participation, from, events, options), to: EctoParticipationRepository
end
