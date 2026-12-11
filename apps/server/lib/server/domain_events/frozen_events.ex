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
    it, in one transaction; once it committed, a warning names the Event,
    the stream message and the error, and
    `[:server, :domain_events, :frozen_event, :frozen]` is emitted. A new frozen Event has its first retry due
    after `:first_retry_delay`.

  The retry schedule is set in `config/config.exs`
  (`config :janus_server, Server.DomainEvents.FrozenEvents`):
  `:first_retry_delay`, 30 seconds.
  """

  import Ecto.Query

  require Logger

  alias Server.DomainEvents.{ConsumerPositions, FrozenEventRow, ParkedStreamMessages, Position}
  alias Server.Repo

  # Emitted once per stream message that froze its Event, or found it
  # frozen; ServerWeb.Telemetry counts it.
  @frozen_event [:server, :domain_events, :frozen_event, :frozen]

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
    :ok = announce_frozen(frozen, held)
    {:ok, frozen}
  end

  @doc """
  Holds back the stream message at `position` of `consumer`, about the
  Event `event_id`, when that Event is frozen for the consumer: parks it as
  a held record of the frozen Event and saves the consumer's checkpoint at
  `position`, in one transaction with the frozen record locked, and answers
  `{:ok, :held}`. When the Event is not frozen
  for the consumer (it resumed since the consumer learnt it was), it
  changes nothing and answers `{:ok, :not_frozen}`: the consumer then
  handles the stream message as any other.
  """
  @spec hold(String.t(), Position.t(), Ecto.UUID.t()) :: {:ok, :held | :not_frozen}
  def hold(consumer, %Position{} = position, event_id) when is_binary(consumer) do
    {:ok, answer} =
      Repo.transact(fn ->
        case lock_frozen(consumer, event_id) do
          nil ->
            {:ok, :not_frozen}

          %FrozenEventRow{} = frozen ->
            {held, notices} = ParkedStreamMessages.hold(consumer, position, frozen.id, nil)
            :ok = ConsumerPositions.save(consumer, position)
            {:ok, {:held, held, notices}}
        end
      end)

    case answer do
      {:held, held, notices} ->
        :ok = ParkedStreamMessages.announce_notices(held, notices)
        {:ok, :held}

      :not_frozen ->
        {:ok, :not_frozen}
    end
  end

  # The Event's frozen record for the consumer, locked, so that a hold, a
  # freeze, an outcome, the retry job and a dismissal touching it take
  # turns; or nil when the Event is not frozen for the consumer.
  defp lock_frozen(consumer, event_id) do
    query =
      from frozen in FrozenEventRow,
        where:
          frozen.consumer == ^consumer and frozen.event_id == ^event_id and
            frozen.status == "frozen",
        lock: "FOR UPDATE"

    Repo.one(query)
  end

  # After the commit, never inside the transaction: a rollback would leave
  # a warning about an Event never frozen.
  defp announce_frozen(frozen, held) do
    consumer = frozen.consumer
    token = Position.to_string(Position.of(held))

    Logger.warning(
      "froze Event #{frozen.event_id} for consumer #{consumer}: a critical handler failed on " <>
        "the stream message at position #{token} (#{held.type}, envelope ID " <>
        "#{held.envelope_id}): #{held.error}. The consumer holds back the Event's later " <>
        "stream messages until this one is handled, retried from " <>
        "#{DateTime.to_iso8601(frozen.next_retry_at)}. List the frozen Events with " <>
        ~s|bin/server eval 'Server.Release.frozen_events("#{consumer}")'|
    )

    :telemetry.execute(@frozen_event, %{count: 1}, %{
      consumer: consumer,
      event_id: frozen.event_id,
      position: token,
      type: held.type,
      envelope_id: held.envelope_id
    })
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
