defmodule Server.EventPlanning.FailingEventRepository do
  @moduledoc """
  The real Postgres repository, except that storing the marking of one
  event as took place, the one the test gave `fail_marking/1`, raises in
  this process, as a statement that fails for that event alone would (a
  deadlock, a statement timeout, a bug in its domain events' mapping).
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.EventRepository

  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @doc "Makes this process's marking of the event with the ID raise."
  @spec fail_marking(String.t()) :: :ok
  def fail_marking(event_id) do
    Process.put(:failing_event_id, event_id)
    :ok
  end

  @impl true
  def mark_took_place(event, events) do
    if event.id.value == Process.get(:failing_event_id),
      do: raise("marking #{event.id.value} as took place failed"),
      else: EctoEventRepository.mark_took_place(event, events)
  end

  @impl true
  def ended_scheduled(now, after_event, limit),
    do: EctoEventRepository.ended_scheduled(now, after_event, limit)

  @impl true
  def next_id, do: EctoEventRepository.next_id()

  @impl true
  def add_draft(event, request, events), do: EctoEventRepository.add_draft(event, request, events)

  @impl true
  def publish(event, events), do: EctoEventRepository.publish(event, events)

  @impl true
  def cancel(event, events), do: EctoEventRepository.cancel(event, events)

  @impl true
  def record_forum_post(event_id, post_id),
    do: EctoEventRepository.record_forum_post(event_id, post_id)

  @impl true
  def fetch(event_id), do: EctoEventRepository.fetch(event_id)

  @impl true
  def latest_time_zone(discord_server_id),
    do: EctoEventRepository.latest_time_zone(discord_server_id)

  @impl true
  def find_draft_request(acting_person_id, idempotency_key),
    do: EctoEventRepository.find_draft_request(acting_person_id, idempotency_key)
end
