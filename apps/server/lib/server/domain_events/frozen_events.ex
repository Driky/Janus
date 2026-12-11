defmodule Server.DomainEvents.FrozenEvents do
  @moduledoc """
  The frozen Events of the outbox's durable consumers: an Event whose
  domain events a consumer holds back, because a critical handler of that
  consumer failed on one of them, in `domain_events.frozen_events`, at most
  one frozen record per consumer and Event.

  The stream messages held back for a frozen Event are parked stream
  messages of the reason `"held"`, tied to it
  (`Server.DomainEvents.ParkedStreamMessages`), so that retention, the
  fold, the listing, replay and dismissal keep working for them.

  - **Freeze** (`freeze/4`): the consumer's critical handler failed on the
    stream message at a position: the Event's frozen record is found or
    created, the stream message parked as a held record of it and the
    consumer's checkpoint saved at its position, so the consumer moves past
    it, in one transaction. A new frozen Event has its first retry due
    after `:first_retry_delay`.

  The retry schedule is set in `config/config.exs`
  (`config :janus_server, Server.DomainEvents.FrozenEvents`):
  `:first_retry_delay`, 30 seconds.
  """

  alias Server.DomainEvents.{ConsumerPositions, FrozenEventRow, ParkedStreamMessages, Position}
  alias Server.Repo

  # The retry schedule's defaults, which config/config.exs sets too: the
  # first retry this long after the freeze, in ms.
  @default_first_retry_delay 30_000

  @doc """
  Freezes the Event `event_id` for `consumer`, whose critical handler
  failed with `error` on the stream message at `position`: finds the
  Event's frozen record, or creates it, and parks the stream message as a
  held record of it, and saves the consumer's checkpoint at `position`, so
  that it resumes after it, in one transaction.
  """
  @spec freeze(String.t(), Position.t(), Ecto.UUID.t(), String.t()) :: {:ok, FrozenEventRow.t()}
  def freeze(consumer, %Position{} = position, event_id, error)
      when is_binary(consumer) and is_binary(error) do
    {:ok, {frozen, held, notices}} =
      Repo.transact(fn ->
        now = DateTime.utc_now()
        frozen = lock_or_create(consumer, event_id, now)
        {held, notices} = ParkedStreamMessages.hold(consumer, position, frozen.id, error)
        :ok = ConsumerPositions.save(consumer, position)
        {:ok, {frozen, held, notices}}
      end)

    :ok = ParkedStreamMessages.announce_notices(held, notices)
    {:ok, frozen}
  end

  # One statement finds the Event's frozen record, created by an overlapping
  # bot maybe, or creates it, and locks it either way. A new one has its
  # first retry due after the first delay; one found keeps its schedule,
  # which is its head's.
  defp lock_or_create(consumer, event_id, now) do
    row = %FrozenEventRow{
      consumer: consumer,
      event_id: event_id,
      status: "frozen",
      frozen_at: now,
      retries: 0,
      next_retry_at: DateTime.add(now, setting(:first_retry_delay), :millisecond),
      updated_at: now
    }

    Repo.insert!(row,
      on_conflict: [set: [updated_at: now]],
      conflict_target: {:unsafe_fragment, "(consumer, event_id) WHERE status = 'frozen'"},
      returning: true
    )
  end

  defp setting(:first_retry_delay), do: setting(:first_retry_delay, @default_first_retry_delay)

  defp setting(key, default) do
    :janus_server
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(key, default)
  end
end
