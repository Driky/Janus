defmodule Server.EventPlanning.LateEventRepository do
  @moduledoc """
  The real Postgres repository, except that a process's first lookup of a
  draft request finds none, as if the other request of a race committed
  just after it looked: the draft that follows then meets the key in the
  table and is refused. Later lookups read the table.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.EventRepository

  alias Server.EventPlanning.Infrastructure.EctoEventRepository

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
  def find_draft_request(acting_person_id, idempotency_key) do
    if Process.put(:looked_once?, true) do
      EctoEventRepository.find_draft_request(acting_person_id, idempotency_key)
    else
      {:error, :not_found}
    end
  end
end
