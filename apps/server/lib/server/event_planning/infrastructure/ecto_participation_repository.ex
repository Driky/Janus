defmodule Server.EventPlanning.Infrastructure.EctoParticipationRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.ParticipationRepository` over Postgres, in
  the `event_planning` schema. It maps the domain's Participation to its
  record, `ParticipationRecord`, and records the domain events of a
  declaration in the outbox, in the same transaction, through
  `Server.DomainEvents.transact/2`.
  """

  @behaviour Server.EventPlanning.Domain.ParticipationRepository

  import Ecto.Query

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventStatus
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Infrastructure.EventRecord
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

  # The primary key, which starts with the event, serves it. A
  # participation keeps the instant it was stored, which is when its
  # participant joined the event.
  @impl true
  @spec roster(EventId.t()) :: [Participation.t()]
  def roster(%EventId{value: event_id}) do
    Repo.all(
      from participation in ParticipationRecord,
        where:
          participation.event_id == ^event_id and
            participation.status in ^Participation.roster_statuses(),
        order_by: [participation.inserted_at, participation.person_id]
    )
    |> Enum.map(&to_domain/1)
  end

  # The primary key, which starts with the event, serves it.
  @impl true
  @spec count_by_status(EventId.t()) :: %{Participation.status() => pos_integer()}
  def count_by_status(%EventId{value: event_id}) do
    Repo.all(
      from participation in ParticipationRecord,
        where: participation.event_id == ^event_id,
        group_by: participation.status,
        select: {participation.status, count()}
    )
    |> Map.new()
  end

  # The participation and its domain events, in one transaction. The event
  # and the Person are the table's key, so they decide a race between two
  # declarations: the insert that comes second waits for the first one's
  # transaction, then skips its row, and this one returns an error, which
  # rolls its transaction back, so the losing InterestDeclared and
  # RosterChanged are never recorded. ON CONFLICT DO NOTHING rather than
  # catching the unique violation keeps the transaction usable until the
  # rollback.
  @impl true
  @spec add(Participation.t(), [struct()]) ::
          :ok | {:error, :participation_exists | :no_longer_open}
  def add(%Participation{} = participation, events) do
    now = DateTime.utc_now()

    row = %{
      event_id: participation.event_id.value,
      person_id: participation.person_id.value,
      status: participation.status,
      inserted_at: now,
      updated_at: now
    }

    result =
      DomainEvents.transact(fn ->
        if takes_interest?(participation.event_id),
          do: insert(row, events),
          else: {:error, :no_longer_open}
      end)

    case result do
      {:ok, :stored, _published} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp insert(row, events) do
    case Repo.insert_all(ParticipationRecord, [row],
           on_conflict: :nothing,
           conflict_target: [:event_id, :person_id]
         ) do
      {1, nil} -> {:ok, :stored, events}
      {0, nil} -> {:error, :participation_exists}
    end
  end

  @impl true
  @spec update(Participation.t(), Participation.status(), [struct()]) :: :ok
  def update(%Participation{} = participation, _from, events) do
    {:ok, :stored, _published} =
      DomainEvents.transact(fn ->
        Repo.update_all(
          from(stored in ParticipationRecord,
            where:
              stored.event_id == ^participation.event_id.value and
                stored.person_id == ^participation.person_id.value
          ),
          set: [status: participation.status, updated_at: DateTime.utc_now()]
        )

        {:ok, :stored, events}
      end)

    :ok
  end

  # The event's status, read in the transaction that stores the
  # participation, its row locked FOR SHARE until the transaction ends: a
  # cancel, which updates the row, waits for this transaction, or this one
  # for the cancel's, so a participation never lands on an event that no
  # longer takes interest, whatever the use case read before.
  defp takes_interest?(%EventId{value: event_id}) do
    status =
      Repo.one(
        from event in EventRecord,
          where: event.id == ^event_id,
          lock: "FOR SHARE",
          select: event.status
      )

    status in EventStatus.taking_interest()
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
