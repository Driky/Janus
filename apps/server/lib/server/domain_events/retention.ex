defmodule Server.DomainEvents.Retention do
  @moduledoc """
  Deletes the outbox rows no consumer needs any more, so the outbox does
  not grow for ever.

  A run deletes the rows recorded (`occurred_at`) before the window
  (`:window`, 30 days in `config/config.exs`) that come strictly before a
  bound in reading order, `(transaction_id, sequence)`: the lowest of every
  consumer's checkpoint (`Server.DomainEvents.ConsumerPositions`), the
  lowest open or replaying parked stream message
  (`Server.DomainEvents.ParkedStreamMessages`, whose replay needs its row)
  and the outbox's last row. So:

  - a consumer with a checkpoint never loses a row it has not read,
    however old: its checkpoint holds back every row past it, and the row
    at the lowest checkpoint stays too;
  - the outbox's last row always stays, so a position the stream handed
    out never lands past the end of the outbox because of a run (the
    stream warns about a `Last-Event-ID` past it), and a checkpoint is
    never above the last row;
  - a consumer that never saved a checkpoint, or whose checkpoint was
    cleared, holds nothing back: it reads from the start of what is
    retained, as any new consumer does.

  Before that, a run deletes the checkpoint, crash record and parked
  stream messages of each retired consumer (`retired?/1`), one no server
  runs any more, in one transaction. A server older than the
  change that retired one still runs it until its container stops, and
  may write them back after the migration that deleted them; deleted at
  every run, such a checkpoint holds back nothing from the first run after
  that server stopped.

  Each batch is one statement that computes the bound and deletes at most
  `:batch_size` rows along the `(transaction_id, sequence)` index, so a
  checkpoint saved between two batches is seen by the next one, and no
  statement holds the outbox for long. Batches go on until one deletes
  fewer rows than the batch size.

  A run then deletes the records of one-time effects
  (`Server.DomainEvents.OneTimeEffects`) whose domain event's row is
  gone, a batch at a time: a consumer claims an effect only of a domain
  event it is handed, and once its row is gone no consumer can be handed
  it again (a replay, a held stream message's retry and a read from the
  start all need the row), so a record lives exactly as long as it can be
  claimed again. It logs at info how many it deleted.

  A run that deletes rows logs at info how many, and emits
  `[:server, :domain_events, :retention, :deleted]` with that `count`.
  When rows past the window stay because a checkpoint, not the window,
  holds them back (rows past a consumer's checkpoint, recorded before the
  window, other than the outbox's last row), the run logs a warning per
  such consumer, naming it, its position and when it last saved, with the
  command that clears a consumer that is gone for good
  (`Server.Release.reset_consumer_positions/1`), and emits
  `[:server, :domain_events, :retention, :held_back]` with the `consumer`
  and its `position`. A consumer gone for good would otherwise keep every
  row from its checkpoint on, silently. Likewise, when an open or
  replaying parked stream message keeps rows recorded before the window,
  the run warns per record, with the commands that replay or dismiss it,
  and emits `[:server, :domain_events, :retention, :parked_held_back]`
  with its `consumer` and `position`.

  The process runs once `:first_run` after it starts (a minute, so a
  server that keeps restarting does not run it at every start), then every
  `:interval` (an hour). A run that fails because the database is away
  (`Server.DomainEvents.Feed.retryable?/1`) logs a warning; any other
  failure, such as a missing table or grant, logs an error with the
  exception. Either way the process lives on and runs again at the next
  interval: crashing would only restart it and its first run, to fail the
  same way. The tests turn the process off (`enabled: false` in
  `config/test.exs`) and call `prune/1` themselves.
  """

  use GenServer

  require Logger

  alias Server.DomainEvents.{ConsumerPositions, Feed, Position}
  alias Server.Repo

  # The consumers no server runs any more. A server older than the change
  # that retired one still runs it until its container stops, so during a
  # rolling deploy it can write its checkpoint, a crash record or a parked
  # stream message back after the migration of that change: a run deletes
  # them before it bounds what it deletes, so such a checkpoint holds back
  # nothing once the older server has stopped.
  #
  # - server:archive_when_took_place archived an Event as soon as it was
  #   marked Took place; the archiving job
  #   (Server.EventPlanning.Infrastructure.ArchivingScheduler) archives it
  #   once its archiving delay has passed instead.
  #
  # An entry can go once no server older than the change that retired it
  # can run against this database, a rollback included.
  @retired_consumers ["server:archive_when_took_place"]

  # The records of the retired consumers, deleted in the one order every
  # write of a consumer's checkpoint, crash record and parked records locks
  # them (see Server.DomainEvents.StreamCrashes): the consumer's advisory
  # lock first (ConsumerPositions.lock/1, which forget_retired_consumers/0
  # takes for each before these), then the checkpoint, the crash record and
  # the parked records, so the deletes never wait in a circle with a write
  # of an older server's consumer.
  @forget_retired_consumers [
    "DELETE FROM domain_events.consumer_positions WHERE consumer = ANY($1)",
    "DELETE FROM domain_events.stream_crashes WHERE consumer = ANY($1)",
    "DELETE FROM domain_events.parked_stream_messages WHERE consumer = ANY($1)"
  ]

  # Emitted once per run that deleted rows; ServerWeb.Telemetry sums it.
  @deleted_event [:server, :domain_events, :retention, :deleted]
  # Emitted once per run for each consumer whose checkpoint holds back
  # rows past the window; ServerWeb.Telemetry counts it.
  @held_back_event [:server, :domain_events, :retention, :held_back]
  # Emitted once per run for each open or replaying parked stream message
  # that holds back rows past the window; ServerWeb.Telemetry counts it.
  @parked_held_back_event [:server, :domain_events, :retention, :parked_held_back]

  # One statement computes the bound and deletes, so the bound and the rows
  # agree: the lowest of every checkpoint, the lowest open or replaying
  # parked stream message (the partial index on its position serves it)
  # and the outbox's last row, which the rows deleted come strictly before. The page walks the
  # (transaction_id, sequence) index from its start, oldest rows first.
  @prune """
  WITH bound AS (
    SELECT transaction_id, sequence FROM (
      (SELECT transaction_id, sequence FROM domain_events.outbox
       ORDER BY transaction_id DESC, sequence DESC
       LIMIT 1)
      UNION ALL
      SELECT transaction_id, sequence FROM domain_events.consumer_positions
      UNION ALL
      (SELECT transaction_id, sequence FROM domain_events.parked_stream_messages
       WHERE status IN ('open', 'replaying')
       ORDER BY transaction_id, sequence
       LIMIT 1)
    ) AS candidates
    ORDER BY transaction_id, sequence
    LIMIT 1
  ),
  doomed AS (
    SELECT outbox.sequence FROM domain_events.outbox, bound
    WHERE (outbox.transaction_id, outbox.sequence) < (bound.transaction_id, bound.sequence)
      AND outbox.occurred_at < $1
    ORDER BY outbox.transaction_id, outbox.sequence
    LIMIT $2
  )
  DELETE FROM domain_events.outbox WHERE sequence IN (SELECT sequence FROM doomed)
  """

  # The consumers whose checkpoint keeps rows past the window: a row past
  # the checkpoint, so one the consumer has not read, recorded before the
  # cutoff, and not the outbox's last row, which stays anyway.
  @held_back """
  SELECT checkpoint.consumer, checkpoint.transaction_id, checkpoint.sequence,
    checkpoint.updated_at
  FROM domain_events.consumer_positions AS checkpoint
  WHERE EXISTS (
    SELECT FROM domain_events.outbox
    WHERE (outbox.transaction_id, outbox.sequence) >
        (checkpoint.transaction_id, checkpoint.sequence)
      AND (outbox.transaction_id, outbox.sequence) < (
        SELECT transaction_id, sequence FROM domain_events.outbox
        ORDER BY transaction_id DESC, sequence DESC
        LIMIT 1
      )
      AND outbox.occurred_at < $1
  )
  ORDER BY checkpoint.consumer
  """

  # The open or replaying parked stream messages that keep rows past the
  # window: a row at or past the parked one (which stays too, unlike the
  # row at a checkpoint's position, which is read already), recorded before
  # the cutoff, and not the outbox's last row, which stays anyway.
  @parked_held_back """
  SELECT parked.consumer, parked.transaction_id, parked.sequence, parked.status,
    parked.parked_at
  FROM domain_events.parked_stream_messages AS parked
  WHERE parked.status IN ('open', 'replaying')
    AND EXISTS (
      SELECT FROM domain_events.outbox
      WHERE (outbox.transaction_id, outbox.sequence) >=
          (parked.transaction_id, parked.sequence)
        AND (outbox.transaction_id, outbox.sequence) < (
          SELECT transaction_id, sequence FROM domain_events.outbox
          ORDER BY transaction_id DESC, sequence DESC
          LIMIT 1
        )
        AND outbox.occurred_at < $1
    )
  ORDER BY parked.consumer, parked.transaction_id, parked.sequence
  """

  # The records of one-time effects whose domain event's row is gone, a
  # batch at a time: no consumer can be handed that domain event again, so
  # none claims its effect again. The outbox's unique index on the Event
  # and its version answers each probe.
  @prune_one_time_effects """
  DELETE FROM domain_events.one_time_effects AS effect
  USING (
    SELECT kept.consumer, kept.effect, kept.event_id, kept.event_version
    FROM domain_events.one_time_effects AS kept
    WHERE NOT EXISTS (
      SELECT FROM domain_events.outbox
      WHERE outbox.payload_event_id = kept.event_id::text
        AND outbox.event_version = kept.event_version
    )
    LIMIT $1
  ) AS doomed
  WHERE (effect.consumer, effect.effect, effect.event_id, effect.event_version) =
    (doomed.consumer, doomed.effect, doomed.event_id, doomed.event_version)
  """

  @typedoc """
  - `:window`: how long a row is kept at least, in ms.
  - `:interval`: the time between two runs, in ms.
  - `:first_run`: the time from the start to the first run, in ms.
  - `:batch_size`: the most rows one statement deletes.
  """
  @type option ::
          {:window, non_neg_integer()}
          | {:interval, pos_integer()}
          | {:first_run, non_neg_integer()}
          | {:batch_size, pos_integer()}

  @spec start_link([option()]) :: GenServer.on_start()
  def start_link(options), do: GenServer.start_link(__MODULE__, options)

  @impl GenServer
  def init(options) do
    _timer = Process.send_after(self(), :run, Keyword.fetch!(options, :first_run))
    {:ok, Keyword.take(options, [:window, :interval, :batch_size])}
  end

  @impl GenServer
  def handle_info(:run, options) do
    interval = Keyword.fetch!(options, :interval)
    :ok = run(options, interval)
    _timer = Process.send_after(self(), :run, interval)
    {:noreply, options}
  end

  defp run(options, interval) do
    _deleted = prune([now: DateTime.utc_now()] ++ options)
    :ok
  rescue
    error -> report_failure(error, __STACKTRACE__, interval)
  end

  # The database away for a moment (Postgres restarting, the pool out of
  # connections) is routine. Any other failure (a missing table or grant,
  # a bug) would fail the same way again: a crash would only restart the
  # process, and its first run, so it is logged as an error and tried
  # again at the next interval, where it stays visible.
  defp report_failure(error, stacktrace, interval) do
    if Feed.retryable?(error) do
      Logger.warning(
        "outbox retention could not run, the database is away; it tries again in " <>
          "#{interval} ms: " <> Exception.message(error)
      )
    else
      Logger.error(
        "outbox retention failed; it tries again in #{interval} ms: " <>
          Exception.format(:error, error, stacktrace)
      )
    end
  end

  @doc """
  Whether `consumer` is retired: no server runs it any more, and a run
  deletes its records (see the moduledoc).
  """
  @spec retired?(String.t()) :: boolean()
  def retired?(consumer) when is_binary(consumer), do: consumer in @retired_consumers

  @doc """
  Runs retention once (see the moduledoc), and returns how many rows it
  deleted. It raises when a statement fails.

  Options: `:window` (ms), `:batch_size` and `:now`, the `DateTime` the
  window counts back from.
  """
  @spec prune(keyword()) :: non_neg_integer()
  def prune(options) do
    window = Keyword.fetch!(options, :window)
    batch_size = Keyword.fetch!(options, :batch_size)
    now = Keyword.fetch!(options, :now)
    cutoff = DateTime.add(now, -window, :millisecond)

    :ok = forget_retired_consumers()
    deleted = delete_batches(cutoff, batch_size, 0)
    if deleted > 0, do: report_deleted(deleted, cutoff)
    effects_deleted = delete_batches(@prune_one_time_effects, [], batch_size, 0)
    if effects_deleted > 0, do: report_effects_deleted(effects_deleted)
    report_held_back(cutoff)
    report_parked_held_back(cutoff)
    deleted
  end

  # In one transaction, so the records of a consumer go together. The
  # consumers' locks come in name order, so two runs take them alike.
  defp forget_retired_consumers do
    {:ok, :ok} =
      Repo.transact(fn ->
        @retired_consumers |> Enum.sort() |> Enum.each(&ConsumerPositions.lock/1)

        Enum.each(@forget_retired_consumers, fn statement ->
          %{num_rows: _deleted} = Repo.query!(statement, [@retired_consumers])
        end)

        {:ok, :ok}
      end)

    :ok
  end

  defp report_parked_held_back(cutoff) do
    %{rows: rows} = Repo.query!(@parked_held_back, [cutoff])

    for [consumer, transaction_id, sequence, status, parked_at] <- rows do
      token = Position.to_string(%Position{transaction_id: transaction_id, sequence: sequence})

      Logger.warning(
        "outbox retention keeps rows recorded before #{DateTime.to_iso8601(cutoff)} from the " <>
          "parked stream message at position #{token} of consumer #{consumer} on: " <>
          "#{parked_since(status, parked_at)}. Replay or dismiss it with bin/server eval " <>
          ~s|'Server.Release.replay_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>")' or bin/server eval | <>
          ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
          ~s|"<Janus admin>", "<reason>")'|
      )

      :telemetry.execute(@parked_held_back_event, %{count: 1}, %{
        consumer: consumer,
        position: token
      })
    end

    :ok
  end

  defp parked_since("open", parked_at), do: "it is open since #{DateTime.to_iso8601(parked_at)}"

  defp parked_since("replaying", parked_at),
    do: "it was parked at #{DateTime.to_iso8601(parked_at)} and a replay of it has no outcome yet"

  defp report_held_back(cutoff) do
    %{rows: rows} = Repo.query!(@held_back, [cutoff])

    for [consumer, transaction_id, sequence, saved_at] <- rows do
      position = %Position{transaction_id: transaction_id, sequence: sequence}

      Logger.warning(
        "outbox retention keeps rows recorded before #{DateTime.to_iso8601(cutoff)} that " <>
          "consumer #{consumer} has not read: its checkpoint, position " <>
          "#{Position.to_string(position)}, was last saved at " <>
          "#{DateTime.to_iso8601(saved_at)}. If that consumer is gone for good, clear its " <>
          "checkpoint with bin/server eval " <>
          ~s|'Server.Release.reset_consumer_positions("#{consumer}")'|
      )

      :telemetry.execute(@held_back_event, %{count: 1}, %{
        consumer: consumer,
        position: Position.to_string(position)
      })
    end

    :ok
  end

  defp report_deleted(deleted, cutoff) do
    Logger.info(
      "outbox retention deleted #{deleted} rows recorded before " <>
        "#{DateTime.to_iso8601(cutoff)}, which every consumer with a checkpoint had read"
    )

    :telemetry.execute(@deleted_event, %{count: deleted}, %{})
  end

  defp report_effects_deleted(deleted) do
    Logger.info(
      "outbox retention deleted #{deleted} records of one-time effects whose domain event's " <>
        "row is gone, which no consumer can be handed again"
    )
  end

  defp delete_batches(cutoff, batch_size, deleted_before),
    do: delete_batches(@prune, [cutoff], batch_size, deleted_before)

  # Each batch is a statement of its own, which computes what it deletes
  # afresh, its batch size its last parameter. A batch size below 1 would
  # never end the loop: it is refused.
  defp delete_batches(statement, parameters, batch_size, deleted_before)
       when is_integer(batch_size) and batch_size > 0 do
    %{num_rows: deleted} = Repo.query!(statement, parameters ++ [batch_size])

    if deleted < batch_size,
      do: deleted_before + deleted,
      else: delete_batches(statement, parameters, batch_size, deleted_before + deleted)
  end
end
