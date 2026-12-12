defmodule Server.EventPlanning.LateParticipationRepository do
  @moduledoc """
  A stand-in for `Server.EventPlanning.Domain.ParticipationRepository`
  that is Postgres's (`EctoParticipationRepository`), except that a
  process's first update first runs the competing write the test gave
  `compete_before_update/1`, and its first add the one it gave
  `compete_before_add/1`, as if another request committed between the
  use case's read of the participation and its write: a cancel, or
  another change of the same participation. Later writes, and a process
  that gave none, write at once.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.ParticipationRepository

  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @doc "Commits `write` before this process's next update, once."
  @spec compete_before_update((-> term())) :: :ok
  def compete_before_update(write) do
    Process.put(:competing_participation_write, write)
    :ok
  end

  @doc "Commits `write` before this process's next add, once."
  @spec compete_before_add((-> term())) :: :ok
  def compete_before_add(write) do
    Process.put(:competing_participation_add, write)
    :ok
  end

  @impl true
  defdelegate fetch(event_id, person_id), to: EctoParticipationRepository

  @impl true
  defdelegate of_person(person_id, event_ids), to: EctoParticipationRepository

  @impl true
  defdelegate roster(event_id), to: EctoParticipationRepository

  @impl true
  defdelegate count_by_status(event_id), to: EctoParticipationRepository

  @impl true
  def add(participation, events, options \\ []) do
    case Process.delete(:competing_participation_add) do
      nil -> :ok
      write -> write.()
    end

    EctoParticipationRepository.add(participation, events, options)
  end

  @impl true
  def update(participation, from, events, options \\ []) do
    case Process.delete(:competing_participation_write) do
      nil -> :ok
      write -> write.()
    end

    EctoParticipationRepository.update(participation, from, events, options)
  end
end
