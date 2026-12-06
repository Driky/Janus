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
  alias Server.EventPlanning.Domain.Event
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
