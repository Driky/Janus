defmodule Server.EventPlanning.Infrastructure.EctoParticipationRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.ParticipationRepository` over Postgres, in
  the `event_planning` schema. It maps the domain's Participation to its
  record, `ParticipationRecord`, and records the domain events of a
  declaration in the outbox, in the same transaction, through
  `Server.DomainEvents.transact/2`.
  """

  @behaviour Server.EventPlanning.Domain.ParticipationRepository

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Infrastructure.ParticipationRecord
  alias Server.Repo

  @impl true
  @spec fetch(EventId.t(), PersonId.t()) :: {:ok, Participation.t()} | {:error, :not_found}
  def fetch(%EventId{value: event_id}, %PersonId{value: person_id}) do
    case Repo.get_by(ParticipationRecord, event_id: event_id, person_id: person_id) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  # The participation and its domain events, in one transaction.
  @impl true
  @spec add(Participation.t(), [struct()]) :: :ok
  def add(%Participation{} = participation, events) do
    {:ok, :stored, _published} =
      DomainEvents.transact(fn ->
        Repo.insert!(%ParticipationRecord{
          event_id: participation.event_id.value,
          person_id: participation.person_id.value,
          status: participation.status
        })

        {:ok, :stored, events}
      end)

    :ok
  end

  # Stored values passed the domain's rules when they were written, so they
  # are trusted here.
  defp to_domain(%ParticipationRecord{} = record) do
    %Participation{
      event_id: EventId.new!(record.event_id),
      person_id: PersonId.new!(record.person_id),
      status: record.status
    }
  end
end
