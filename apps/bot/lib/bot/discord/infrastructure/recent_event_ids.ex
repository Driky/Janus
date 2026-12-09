defmodule Bot.Discord.Infrastructure.RecentEventIds do
  @moduledoc """
  The envelope IDs of the domain events the bot handled recently, so
  that a domain event the server delivers again, after a reconnect, is
  not handled twice (see `Bot.Discord.Infrastructure.DomainEventStream`).

  It holds at most its capacity of envelope IDs: past it, the oldest is
  forgotten first, so a stream open for months does not grow without
  limit. A domain event delivered again after its envelope ID was
  forgotten is handled again, which every handler must bear anyway (see
  `Bot.Discord.Infrastructure.DomainEventHandler`).
  """

  @opaque t :: %__MODULE__{
            capacity: pos_integer(),
            size: non_neg_integer(),
            ids: MapSet.t(String.t()),
            order: :queue.queue(String.t())
          }

  # The empty set and queue are built in new/1: a default here would be a
  # literal of their opaque types, which Dialyzer refuses.
  @enforce_keys [:capacity, :ids, :order]
  defstruct [:capacity, :ids, :order, size: 0]

  @doc "No envelope IDs, keeping at most `capacity` of them."
  @spec new(pos_integer()) :: t()
  def new(capacity) when is_integer(capacity) and capacity > 0,
    do: %__MODULE__{capacity: capacity, ids: MapSet.new(), order: :queue.new()}

  @doc """
  Remembers `event_id`, an envelope ID it does not hold yet, forgetting
  the oldest one when it would hold more than its capacity.
  """
  @spec put(t(), String.t()) :: t()
  def put(%__MODULE__{} = recent, event_id) do
    recent = %{
      recent
      | size: recent.size + 1,
        ids: MapSet.put(recent.ids, event_id),
        order: :queue.in(event_id, recent.order)
    }

    if recent.size > recent.capacity, do: forget_oldest(recent), else: recent
  end

  @doc "Whether `event_id` is among the envelope IDs remembered."
  @spec member?(t(), String.t()) :: boolean()
  def member?(%__MODULE__{} = recent, event_id), do: MapSet.member?(recent.ids, event_id)

  defp forget_oldest(recent) do
    {{:value, oldest}, order} = :queue.out(recent.order)
    %{recent | size: recent.size - 1, ids: MapSet.delete(recent.ids, oldest), order: order}
  end
end
