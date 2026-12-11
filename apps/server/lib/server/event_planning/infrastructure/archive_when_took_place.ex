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

  An event the domain refuses to archive (an ID no event has, or one that
  is no EventId, or an event that did not take place, which only a row
  written past the repository, or a later status, could make it) is
  logged as an error and left as it is: handling it again would be
  refused the same way, so the consumer moves past it. So is an
  `EventTookPlace` that names no event, which only a row written past the
  repository could be, logged with its envelope ID. Each event archived is logged at info and emits
  `[:server, :event_planning, :archiving, :archived]`. Anything that
  raises goes to the consumer, which tells the database away from a crash
  (`Server.DomainEvents.Consumer`).

  The consumer hands it the outbox in position order, which is not always
  the order of an Event's versions: an `EventTookPlace` may come before a
  domain event of its Event with a lower Event version (an early row).
  The policy needs no other order, so it reads no Event version. It acts
  on `EventTookPlace` alone and remembers nothing of the domain events
  before it, and what it does follows the event as stored, not the
  domain events: the use case reads the event and the repository archives
  it only while the stored event still took place, in a statement that
  takes the row's lock and advances its version. Every lower version of
  the Event committed before its `EventTookPlace` could be read, and none
  can change what archiving does, so handing the `EventTookPlace` on
  before them or after them archives the same event the same way, and
  its `EventArchived` takes the Event's next version either way.
  """

  @behaviour Server.DomainEvents.ConsumerHandler

  require Logger

  # Emitted once per event archived; ServerWeb.Telemetry sums it.
  @archived_event [:server, :event_planning, :archiving, :archived]

  alias Server.DomainEvents.StoredEvent
  alias Server.EventPlanning.Application.ArchiveEvent
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @impl true
  def handle(%StoredEvent{type: "EventTookPlace", payload: %{"event_id" => event_id}})
      when is_binary(event_id) do
    case ArchiveEvent.run(EctoEventRepository, %{event_id: event_id}) do
      {:ok, :archived} -> report_archived(event_id)
      # Delivered again (a crash before the checkpoint's save, a replay):
      # nothing more to do.
      {:ok, :already_done} -> :ok
      {:error, reason} -> report_refused(event_id, reason)
    end
  end

  # Its contract requires the event's ID, so only a row written past the
  # repository names none: no event can be archived for it, and handling
  # it again would find none the same way, so the consumer moves past it,
  # and the log names it for a Janus admin.
  def handle(%StoredEvent{type: "EventTookPlace", event_id: envelope_id}) do
    Logger.error(
      "the EventTookPlace of envelope ID #{envelope_id} names no event, so none is " <>
        "archived for it: it is left as it is"
    )
  end

  def handle(%StoredEvent{}), do: :ok

  # Handling it again would be refused the same way, so the consumer moves
  # past it, and the log says why the event was left as it is.
  defp report_refused(event_id, reason) do
    Logger.error(
      "archiving event #{event_id}, which an EventTookPlace names, was refused, " <>
        "#{reason}: it is left as it is"
    )
  end

  defp report_archived(event_id) do
    Logger.info("archived event #{event_id}, which took place with no expenses: it is done")
    :telemetry.execute(@archived_event, %{count: 1}, %{event_id: event_id})
  end
end
