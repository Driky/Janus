defmodule Bot.Discord.Infrastructure.RecentEventVersions do
  @moduledoc """
  The last Event version the bot dispatched for each Event it saw
  recently, live or replayed, so that it can tell a domain event that
  comes late (at or below that version) or after a gap (past the next
  one) from one in order (see
  `Bot.Discord.Infrastructure.DomainEventStream`).

  It holds at most its capacity of Events: past it, the one seen least
  recently is forgotten first, so a stream open for months does not grow
  without limit. A domain event of an Event forgotten, or of one never
  seen since a restart, is taken as in order.
  """

  @opaque t :: %__MODULE__{
            capacity: pos_integer(),
            tick: non_neg_integer(),
            versions: %{String.t() => {pos_integer(), non_neg_integer()}},
            by_tick: :gb_trees.tree(non_neg_integer(), String.t())
          }

  # The empty tree is built in new/1: a default here would be a literal of
  # its opaque type, which Dialyzer refuses.
  @enforce_keys [:capacity, :by_tick]
  defstruct [:capacity, :by_tick, tick: 0, versions: %{}]

  @doc "No Event, keeping at most `capacity` of them."
  @spec new(pos_integer()) :: t()
  def new(capacity) when is_integer(capacity) and capacity > 0,
    do: %__MODULE__{capacity: capacity, by_tick: :gb_trees.empty()}

  @doc "The last Event version dispatched for the Event `event_id`, or nil when none is known."
  @spec last(t(), String.t()) :: pos_integer() | nil
  def last(%__MODULE__{} = recent, event_id) do
    case Map.fetch(recent.versions, event_id) do
      {:ok, {version, _tick}} -> version
      :error -> nil
    end
  end

  @doc """
  Remembers that a domain event of the Event `event_id` with the Event
  version `event_version` was dispatched: the Event's last version becomes
  the higher of the two, and the Event the one seen most recently. The one
  seen least recently is forgotten when it would hold more than its
  capacity.
  """
  @spec put(t(), String.t(), pos_integer()) :: t()
  def put(%__MODULE__{} = recent, event_id, event_version) do
    {last, by_tick} =
      case Map.fetch(recent.versions, event_id) do
        {:ok, {last, tick}} -> {last, :gb_trees.delete(tick, recent.by_tick)}
        :error -> {event_version, recent.by_tick}
      end

    tick = recent.tick + 1

    recent = %{
      recent
      | tick: tick,
        versions: Map.put(recent.versions, event_id, {max(last, event_version), tick}),
        by_tick: :gb_trees.insert(tick, event_id, by_tick)
    }

    if map_size(recent.versions) > recent.capacity, do: forget_least_recent(recent), else: recent
  end

  defp forget_least_recent(recent) do
    {_tick, event_id, by_tick} = :gb_trees.take_smallest(recent.by_tick)
    %{recent | versions: Map.delete(recent.versions, event_id), by_tick: by_tick}
  end
end
