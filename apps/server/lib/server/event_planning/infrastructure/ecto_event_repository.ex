defmodule Server.EventPlanning.Infrastructure.EctoEventRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.EventRepository` over Postgres, in the
  `event_planning` schema. It maps the domain's Event and DraftRequest to
  their records, `EventRecord` and `DraftRequestRecord`, and records the
  domain events of a draft in the outbox, in the same transaction, through
  `Server.DomainEvents.transact/2`.
  """

  @behaviour Server.EventPlanning.Domain.EventRepository

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title
  alias Server.EventPlanning.Infrastructure.DraftRequestRecord
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.Repo

  @impl true
  @spec add_draft(Event.t(), DraftRequest.t(), [struct()]) :: :ok
  def add_draft(%Event{} = event, %DraftRequest{} = request, events) do
    {:ok, :stored, _published} =
      DomainEvents.transact(fn ->
        Repo.insert!(event_record(event))
        Repo.insert!(request_record(request))
        {:ok, :stored, events}
      end)

    :ok
  end

  @impl true
  @spec fetch(EventId.t()) :: {:ok, Event.t()} | {:error, :not_found}
  def fetch(%EventId{value: event_id}) do
    case Repo.get(EventRecord, event_id) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  @impl true
  @spec find_draft_request(PersonId.t(), IdempotencyKey.t()) ::
          {:ok, DraftRequest.t()} | {:error, :not_found}
  def find_draft_request(%PersonId{value: person_id}, %IdempotencyKey{value: key}) do
    case Repo.get_by(DraftRequestRecord, acting_person_id: person_id, idempotency_key: key) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  # Stored values passed the domain's rules when they were written, so they
  # are trusted here.
  defp to_domain(%EventRecord{} = record) do
    %Event{
      id: EventId.new!(record.id),
      discord_server_id: DiscordServerId.new!(record.discord_server_id),
      status: record.status,
      title: Title.new!(record.title),
      description: Description.new!(record.description),
      schedule: schedule(record),
      organizer_ids: Enum.map(record.organizer_ids, &PersonId.new!/1)
    }
  end

  defp to_domain(%DraftRequestRecord{} = record) do
    %DraftRequest{
      acting_person_id: PersonId.new!(record.acting_person_id),
      idempotency_key: IdempotencyKey.new!(record.idempotency_key),
      event_id: EventId.new!(record.event_id),
      discord_server_id: record.discord_server_id,
      title: record.title,
      description: record.description,
      starts_at: record.starts_at,
      time_zone: record.time_zone,
      duration_minutes: record.duration_minutes
    }
  end

  defp schedule(%EventRecord{starts_at: starts_at} = record) do
    %Schedule{
      starts_at: starts_at,
      time_zone: TimeZone.new!(record.time_zone),
      duration: EventDuration.new!(record.duration_minutes)
    }
  end

  defp event_record(%Event{} = event) do
    %EventRecord{
      id: event.id.value,
      discord_server_id: event.discord_server_id.value,
      status: event.status,
      title: event.title.value,
      description: event.description.value,
      starts_at: event.schedule.starts_at,
      time_zone: event.schedule.time_zone.name,
      duration_minutes: event.schedule.duration.minutes,
      organizer_ids: Enum.map(event.organizer_ids, & &1.value)
    }
  end

  defp request_record(%DraftRequest{} = request) do
    %DraftRequestRecord{
      acting_person_id: request.acting_person_id.value,
      idempotency_key: request.idempotency_key.value,
      event_id: request.event_id.value,
      discord_server_id: request.discord_server_id,
      title: request.title,
      description: request.description,
      starts_at: request.starts_at,
      time_zone: request.time_zone,
      duration_minutes: request.duration_minutes
    }
  end
end
