defmodule Server.EventPlanning.Infrastructure.EctoParticipationRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.ParticipationRepository` over Postgres, in
  the `event_planning` schema. It maps the domain's Participation to its
  record, `ParticipationRecord`, and records the domain events of a new
  participation, or of a change of its status, in the outbox, in the same
  transaction, through `Server.DomainEvents.transact/2`.

  Each such transaction starts with one statement that checks that the
  event still takes the participation's status and advances its Event
  version, under the event row's exclusive lock (see
  `Server.EventPlanning.Infrastructure.EventVersions`): the commands on one
  event, its participations' included, take turns, each a few
  milliseconds, which serializes RSVP clicks on one event.
  """

  @behaviour Server.EventPlanning.Domain.ParticipationRepository

  import Ecto.Query

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventStatus
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.ParticipationRepository
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.Infrastructure.EventVersions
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

  # The primary key, the event then the Person, serves it, one probe per
  # event.
  @impl true
  @spec of_person(PersonId.t(), [EventId.t()]) :: [Participation.t()]
  def of_person(%PersonId{value: person_id}, event_ids) do
    event_ids = Enum.map(event_ids, & &1.value)

    Repo.all(
      from participation in ParticipationRecord,
        where: participation.person_id == ^person_id and participation.event_id in ^event_ids
    )
    |> Enum.map(&to_domain/1)
  end

  # The primary key, which starts with the event, serves it. A
  # participation on the roster holds the instant its participant joined
  # it, `joined_at`.
  @impl true
  @spec roster(EventId.t()) :: [Participation.t()]
  def roster(%EventId{value: event_id}) do
    Repo.all(
      from participation in ParticipationRecord,
        where:
          participation.event_id == ^event_id and
            participation.status in ^Participation.roster_statuses(),
        order_by: [participation.joined_at, participation.person_id]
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
  @spec add(Participation.t(), [struct()], ParticipationRepository.write_options()) ::
          :ok | {:error, :participation_exists | :no_longer_open | :date_changed}
  def add(%Participation{} = participation, events, options \\ []) do
    now = DateTime.utc_now()

    row = %{
      event_id: participation.event_id.value,
      person_id: participation.person_id.value,
      status: participation.status,
      joined_at: if(participation.status in Participation.roster_statuses(), do: now),
      inserted_at: now,
      updated_at: now
    }

    result =
      DomainEvents.transact(fn ->
        case advance_if_open(participation.event_id, participation.status, events, options) do
          {:ok, event_version} -> insert(row, EventVersions.pair(events, event_version))
          {:error, reason} -> {:error, reason}
        end
      end)

    case result do
      {:ok, :stored, _published} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp insert(row, versioned) do
    case Repo.insert_all(ParticipationRecord, [row],
           on_conflict: :nothing,
           conflict_target: [:event_id, :person_id]
         ) do
      {1, nil} -> {:ok, :stored, versioned}
      {0, nil} -> {:error, :participation_exists}
    end
  end

  # The new status and its domain events, in one transaction, conditional
  # on the stored participation still being in the status the caller read:
  # of two changes racing, the update that comes second waits for the
  # first one's transaction, then finds the row in another status and
  # changes nothing, and this one returns an error, which rolls its
  # transaction back, so the losing domain events are never recorded. A
  # participant who joins the roster takes the instant they join it, and
  # one already on it keeps theirs.
  @impl true
  @spec update(
          Participation.t(),
          Participation.status(),
          [struct()],
          ParticipationRepository.write_options()
        ) :: :ok | {:error, :status_changed | :no_longer_open | :date_changed}
  def update(%Participation{} = participation, from, events, options \\ []) do
    result =
      DomainEvents.transact(fn ->
        case advance_if_open(participation.event_id, participation.status, events, options) do
          {:ok, event_version} ->
            change_status(participation, from, EventVersions.pair(events, event_version))

          {:error, reason} ->
            {:error, reason}
        end
      end)

    case result do
      {:ok, :stored, _published} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp change_status(participation, from, versioned) do
    now = DateTime.utc_now()

    changes =
      [status: participation.status, updated_at: now] ++ joined(participation.status, from, now)

    changed =
      Repo.update_all(
        from(stored in ParticipationRecord,
          where:
            stored.event_id == ^participation.event_id.value and
              stored.person_id == ^participation.person_id.value and
              stored.status == ^from
        ),
        set: changes
      )

    case changed do
      {1, nil} -> {:ok, :stored, versioned}
      {0, nil} -> {:error, :status_changed}
    end
  end

  # When the participant joined the roster, once their status changes
  # from `from`: now when they join it, nil when they leave it, and left
  # as stored when they stay on it, from Interested to Going or back. Nil
  # off the roster leaves no stale place for a later return to keep.
  defp joined(status, from, now) do
    case {status in Participation.roster_statuses(), from in Participation.roster_statuses()} do
      {true, false} -> [joined_at: now]
      {false, _from_on_roster} -> [joined_at: nil]
      {true, true} -> []
    end
  end

  # The transaction's first statement, one UPDATE: it checks that the
  # event still takes the participation's status and advances its Event
  # version by the domain events recorded, under the row's exclusive lock
  # until the transaction ends, and returns the new version, or nothing
  # when the event no longer takes that status. A cancel, the scheduler
  # marking it took place, or another change of a participation of the
  # same event, which all update the row, waits for this transaction, or
  # this one for theirs, and then reads the row they committed: so a
  # participation never lands in a status the event no longer takes,
  # whatever the use case read before, and the commands on one event are
  # serialized, each taking its versions after the last one committed. A
  # read FOR SHARE followed by this update would deadlock two changes of
  # one event, each waiting for the other's share lock to upgrade. The
  # statement also returns the number of the event's date as the lock
  # holds it, and whether that date changed since publishing, so a change
  # decided for another date, or from a button with no number once a date
  # set or a reschedule changed it, is refused before anything else is
  # written, the transaction rolling the version back. A change decided
  # for no date, an interest or a withdrawal, names none in `options`, and
  # no date refuses it.
  defp advance_if_open(%EventId{value: event_id}, participation_status, events, options) do
    query =
      from event in EventRecord,
        where: event.id == ^event_id and event.status in ^taking(participation_status),
        select: {event.version, event.schedule_event_version, event.date_changed_since_publishing}

    case Repo.update_all(query, inc: [version: EventVersions.advance_by(events)]) do
      {1, [{event_version, schedule_event_version, date_changed_since_publishing}]} ->
        if answers_current_date?(
             Keyword.fetch(options, :seen_schedule_event_version),
             schedule_event_version,
             date_changed_since_publishing
           ),
           do: {:ok, event_version},
           else: {:error, :date_changed}

      {0, []} ->
        {:error, :no_longer_open}
    end
  end

  # The rule of `Event.answers_current_date/2`, on the row as the lock
  # holds it, for a change decided for a date: a button with no number,
  # whose number is nil, answers only the date publishing set. A change
  # that names no number at all was decided for no date.
  defp answers_current_date?(:error = _no_date, _schedule_event_version, _changed?), do: true

  defp answers_current_date?({:ok, nil}, _schedule_event_version, changed?), do: not changed?

  defp answers_current_date?({:ok, seen}, schedule_event_version, _changed?),
    do: seen == schedule_event_version

  defp taking(:interested), do: EventStatus.taking_interest()
  defp taking(:going), do: EventStatus.taking_going()
  defp taking(:declined), do: EventStatus.taking_decline()
  defp taking(:withdrawn), do: EventStatus.taking_withdrawal()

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
