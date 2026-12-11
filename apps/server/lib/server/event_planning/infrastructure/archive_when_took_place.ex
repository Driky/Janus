defmodule Server.EventPlanning.Infrastructure.ArchiveWhenTookPlace do
  @moduledoc """
  The policy "settled, or no money involved: archive": once an event took
  place with no expenses, it is archived, Done, and records
  `EventArchived`, from which the bot gives its post the Done tag, then
  closes and locks it.

  The Expenses and Settlement context is not built yet, so no expense is
  ever recorded and every event that took place has none: the policy
  archives every event an `EventTookPlace` names, through
  `Server.EventPlanning.Application.ArchiveEvent`, as the took place
  scheduler runs its use case: from inside the context, not through its
  root. The story that records
  expenses adds the condition, an event with expenses going on to Settling
  up instead.
  """

  @behaviour Server.DomainEvents.ConsumerHandler

  require Logger

  # Emitted once per event archived; ServerWeb.Telemetry sums it.
  @archived_event [:server, :event_planning, :archiving, :archived]

  alias Server.DomainEvents.StoredEvent
  alias Server.EventPlanning.Application.ArchiveEvent
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @impl true
  def handle(%StoredEvent{type: "EventTookPlace", payload: %{"event_id" => event_id}}) do
    case ArchiveEvent.run(EctoEventRepository, %{event_id: event_id}) do
      {:ok, :archived} -> report_archived(event_id)
      # Delivered again (a crash before the checkpoint's save, a replay):
      # nothing more to do.
      {:ok, :already_done} -> :ok
    end
  end

  def handle(%StoredEvent{}), do: :ok

  defp report_archived(event_id) do
    Logger.info("archived event #{event_id}, which took place with no expenses: it is done")
    :telemetry.execute(@archived_event, %{count: 1}, %{event_id: event_id})
  end
end
