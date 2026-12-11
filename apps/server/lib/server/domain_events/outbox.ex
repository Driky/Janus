defmodule Server.DomainEvents.Outbox do
  @moduledoc """
  Appends domain events to `domain_events.outbox`, inside the caller's
  transaction.

  ## Order without a lock

  Appends take no lock, so concurrent commands that record domain events
  never wait on each other. Each row records the ID of the top-level
  transaction that wrote it (the column default, `pg_current_xact_id()`,
  which a savepoint does not change), and its `sequence` orders the rows of
  one transaction, one insert per domain event in list order. Readers read
  the outbox in `(transaction_id, sequence)` order and only past the
  visibility horizon, the oldest transaction still open:
  `Server.DomainEvents.Feed` explains why a reader that resumes from its
  position then never skips a domain event, and why the horizon adds latency
  but never loses one.

  Gaps are expected: a transaction that appends and then rolls back has
  used its sequence numbers, and they are never handed out again. A
  reader must not wait for a missing number. So are rows missing at the
  start of the outbox: `Server.DomainEvents.Retention` deletes the rows
  past its window that every consumer with a checkpoint has read.
  """

  require Logger

  alias Server.DomainEvents.{
    ConsumerPositions,
    Contract,
    OutboxRow,
    Position,
    Published,
    VersionedDomainEvent
  }

  alias Server.Repo

  @doc """
  Inserts one row per domain event, in list order, and returns the domain
  events as published, with the identity Postgres gave each row. A domain
  event about an Event comes as a `Server.DomainEvents.VersionedDomainEvent`,
  whose Event version its row carries, and it raises `ArgumentError` for
  one that comes bare, or for a domain event about no Event that comes
  with a version, so the command rolls back.
  """
  @spec append([struct()]) :: [Published.t()]
  def append([]), do: []

  def append(events) do
    rows = Enum.map(events, &row/1)

    # One insert per domain event, in list order, so each row is paired with
    # its own domain event without relying on the order a multi-row
    # RETURNING gives.
    Enum.zip_with(rows, events, &published(Repo.insert!(&1), domain_event(&2)))
  end

  defp row(%VersionedDomainEvent{domain_event: domain_event, event_version: event_version}) do
    row = unversioned_row(domain_event)

    if not about_event?(row.payload) do
      raise ArgumentError,
            "#{row.type} is about no Event (its payload names no event_id) but comes with " <>
              "Event version #{event_version}: only a domain event about an Event takes one, " <>
              "so hand it to Server.DomainEvents.transact/2 bare, not as a " <>
              "Server.DomainEvents.VersionedDomainEvent"
    end

    %{row | event_version: event_version}
  end

  defp row(domain_event) do
    row = unversioned_row(domain_event)

    if about_event?(row.payload) do
      raise ArgumentError,
            "#{row.type} names an Event (its payload's event_id) but comes without its Event " <>
              "version: a command that records a domain event about an Event advances the " <>
              "Event's version on its row, in its transaction, by one per domain event, and " <>
              "hands each to Server.DomainEvents.transact/2 as a " <>
              "Server.DomainEvents.VersionedDomainEvent with the version it produced (see " <>
              "Server.EventPlanning.Infrastructure.EventVersions)"
    end

    row
  end

  defp unversioned_row(domain_event),
    do: %OutboxRow{type: Contract.type(domain_event), payload: Contract.payload(domain_event)}

  # A payload names an Event when its event_id is set, with an atom key or
  # a string one: the rule the outbox's check applies to the JSON stored.
  defp about_event?(payload),
    do: Map.get(payload, :event_id, Map.get(payload, "event_id")) != nil

  defp domain_event(%VersionedDomainEvent{domain_event: domain_event}), do: domain_event
  defp domain_event(domain_event), do: domain_event

  @doc """
  Folds the outbox into transaction 0 after a restore, moving the
  positions of the parked stream messages with their rows and clearing
  every consumer's checkpoint and crash record when it moves rows, and
  returns how many rows it moved. See `Server.DomainEvents.adopt_restored_rows/0`.
  """
  @spec adopt_restored_rows() :: non_neg_integer()
  def adopt_restored_rows do
    {:ok, {moved, cleared, parked_left}} = Repo.transact(&fold/0)

    if moved > 0 do
      Logger.warning(
        "moved #{moved} outbox rows into transaction 0: the outbox holds rows of another " <>
          "database (was it restored into a new Postgres cluster?); " <> cleared_text(cleared)
      )
    end

    Enum.each(parked_left, &warn_parked_left/1)
    moved
  end

  # A record left where it was points at no outbox row now (the row at its
  # sequence, if any, moved to transaction 0 with the record that took it),
  # so it can never be replayed. One still open or replaying is the Janus
  # admin's to dismiss; a closed one needs nothing, so it is logged at debug.
  defp warn_parked_left({consumer, position, status}) when status in ["open", "replaying"] do
    token = Position.to_string(position)

    Logger.warning(
      "left the parked stream message of consumer #{consumer} at position #{token} where " <>
        "it is, #{status}: another of that consumer's parked stream messages took its " <>
        "sequence in transaction 0, and no outbox row is at its position now, so it cannot " <>
        "be replayed. A Janus admin lists it with bin/server eval " <>
        ~s|'Server.Release.parked_stream_messages("#{consumer}")', finds out why it was | <>
        "parked, and dismisses it with bin/server eval " <>
        ~s|'Server.Release.dismiss_parked_stream_message("#{consumer}", "#{token}", | <>
        ~s|"<Janus admin>", "<reason>")'|
    )
  end

  defp warn_parked_left({consumer, position, status}) do
    Logger.debug(
      "left the parked stream message of consumer #{consumer} at position " <>
        "#{Position.to_string(position)} where it is, #{status}: another of that consumer's " <>
        "parked stream messages took its sequence in transaction 0"
    )
  end

  # One statement, so the check, the parked stream messages' move and the
  # rows' move share one snapshot: the parked records are chosen on the
  # positions the rows had before the fold.
  #
  # The check: as in Server.DomainEvents.Feed.foreign?/1, the rows of the
  # running transaction itself are not another database's: that only
  # happens in tests, under the SQL sandbox.
  #
  # The parked stream messages point at their rows by position: they move
  # into transaction 0 with them, keeping their sequence, so a replay and
  # retention still find their rows. The outbox's sequences are unique, so
  # two parked records of one consumer cannot meet at one sequence, but for
  # a record parked at a position no row held (one a consumer reported
  # without being sent it): moving both would break the unique constraint,
  # and so the fold and the start. Of the records of one consumer at one
  # sequence, one moves at most, and none when that consumer has one in
  # transaction 0 at that sequence already: the one parked where the row
  # is, the stream message that crashed, then one open or replaying, which
  # a Janus admin still has to deal with, over a closed one, then the first
  # parked.
  @fold """
  WITH restored AS (
    SELECT EXISTS (
      SELECT FROM domain_events.outbox
      WHERE transaction_id >= pg_snapshot_xmax(pg_current_snapshot())
        AND transaction_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
    ) AS present
  ),
  moving_parked AS (
    SELECT DISTINCT ON (candidate.consumer, candidate.sequence) candidate.id
    FROM domain_events.parked_stream_messages AS candidate, restored
    WHERE restored.present
      AND candidate.transaction_id <> '0'
      AND NOT EXISTS (
        SELECT FROM domain_events.parked_stream_messages AS other
        WHERE other.consumer = candidate.consumer
          AND other.transaction_id = '0'
          AND other.sequence = candidate.sequence
      )
    ORDER BY candidate.consumer, candidate.sequence,
      EXISTS (
        SELECT FROM domain_events.outbox
        WHERE (outbox.transaction_id, outbox.sequence) =
          (candidate.transaction_id, candidate.sequence)
      ) DESC,
      candidate.status IN ('open', 'replaying') DESC,
      candidate.id
  ),
  parked_moved AS (
    UPDATE domain_events.parked_stream_messages AS parked SET transaction_id = '0'
    FROM moving_parked
    WHERE parked.id = moving_parked.id
    RETURNING parked.id
  ),
  rows_moved AS (
    UPDATE domain_events.outbox SET transaction_id = '0'
    FROM restored
    WHERE restored.present AND outbox.transaction_id <> '0'
    RETURNING outbox.sequence
  )
  SELECT count(*) FROM rows_moved
  """

  # The fold reorders the restored history against every position with a
  # transaction above 0, so a consumer resuming from its checkpoint would
  # skip the restored rows it had not read yet: the checkpoints go in the
  # same transaction as the fold, and only when it moves rows.
  defp fold do
    %{rows: [[moved]]} = Repo.query!(@fold)

    {cleared, parked_left} =
      if moved > 0, do: {ConsumerPositions.reset_all(), parked_left()}, else: {[], []}

    {:ok, {moved, cleared, parked_left}}
  end

  # The consumer, position and status of each parked record the fold left
  # where it was, for the warning after the commit.
  defp parked_left do
    %{rows: left} =
      Repo.query!("""
      SELECT consumer, transaction_id, sequence, status
      FROM domain_events.parked_stream_messages
      WHERE transaction_id <> '0'
      ORDER BY consumer, transaction_id, sequence
      """)

    for [consumer, transaction_id, sequence, status] <- left,
        do: {consumer, %Position{transaction_id: transaction_id, sequence: sequence}, status}
  end

  defp cleared_text([]), do: "no consumer had a stream checkpoint to clear"

  defp cleared_text(cleared) do
    "cleared the stream checkpoints of #{Enum.join(cleared, ", ")}, so those consumers read " <>
      "the stream from the start"
  end

  defp published(%OutboxRow{} = row, event) do
    %Published{
      transaction_id: row.transaction_id,
      sequence: row.sequence,
      event_id: row.event_id,
      event_version: row.event_version,
      type: row.type,
      occurred_at: row.occurred_at,
      event: event
    }
  end
end
