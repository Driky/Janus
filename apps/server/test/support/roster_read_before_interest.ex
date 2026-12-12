defmodule Server.EventPlanning.RosterReadBeforeInterest do
  @moduledoc """
  A stand-in for `Server.EventPlanning.Domain.ParticipationRepository`
  whose `roster/1` is empty, as one read before an Interested click
  committed would be, while every other read and write is Postgres's
  (`EctoParticipationRepository`): the participation read after that
  commit finds the Person Interested whom the roster left out.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.ParticipationRepository

  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @impl true
  def of_person(person_id, event_ids),
    do: EctoParticipationRepository.of_person(person_id, event_ids)

  @impl true
  defdelegate fetch(event_id, person_id), to: EctoParticipationRepository

  @impl true
  def roster(_event_id), do: []

  @impl true
  defdelegate count_by_status(event_id), to: EctoParticipationRepository

  @impl true
  defdelegate add(participation, events, options), to: EctoParticipationRepository

  @impl true
  defdelegate update(participation, from, events, options), to: EctoParticipationRepository
end
