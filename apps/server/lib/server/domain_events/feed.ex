defmodule Server.DomainEvents.Feed do
  @moduledoc """
  The read side of the outbox, for its durable consumers, such as the
  domain event stream the bot reads (`ServerWeb.DomainEventStream`):
  `list_after/2` reads the domain events past a
  `Server.DomainEvents.Position`, and `subscribe/1` wakes a reader once a
  command has committed new domain events.

  ## Reading order and the visibility horizon

  Appends take no lock, so commands that record domain events never wait on
  each other. Each row records the ID of the top-level transaction that
  wrote it (`pg_current_xact_id()`), and the outbox is read in
  `(transaction_id, sequence)` order: the transaction first, then the order
  of its rows, which is the order its domain events were recorded in.

  Across transactions, that is the order in which they took their IDs, at
  their first write, not the order in which they committed: a domain event
  can come before a domain event that caused it, when its transaction took
  its ID before the other one committed (a command that wrote first, then
  read what another command committed and recorded a domain event because of
  it). The domain events of one transaction keep their order. The order in
  which an Event changed is its Event version, which each domain event
  about an Event carries: a row read before a row of the same Event with a
  lower version is early, which each read says, and the domain event
  stream holds it back so the server restores the Event's order (see
  `Server.DomainEvents.FrozenEvents`). Telling whether a row is early
  walks the index entries of every lower version of its Event, from the
  outbox's index alone (an index-only scan): its cost grows with the
  Event's version, not with the size of the outbox.

  A reader only gets rows past the visibility horizon: rows whose
  transaction ID is below the `xmin` of the reading statement's own
  snapshot. Every transaction ID below `xmin` belongs to a transaction that
  has ended, so its rows are final; any transaction that can still commit
  has an ID at or above `xmin`, so above every position already served,
  and `xmin` never goes down. A reader that resumes from its position
  therefore never skips a row. The horizon is computed in the same
  statement as the read, from that statement's snapshot, so the rows read
  and the horizon agree: a horizon read by a separate query would let a
  transaction commit in between and be skipped. Ordering by `sequence`
  first would not do: a transaction that took a lower sequence can still
  be open while a later one is served.

  The horizon adds latency, never loss: a row is held back while any older
  transaction that wrote anything is still open, anywhere on the Postgres
  cluster (any database), so any write transaction that overlaps a commit
  delays its rows until it ends, however short, and a long one for as
  long as it stays open. `list_after/2` says when committed rows wait
  behind the horizon, so a reader can read again soon. `xmin` comes from the snapshot of the server the
  query runs on, so the outbox must be read from the primary: a replica's
  snapshot does not give the primary's horizon.

  A transaction always sees its own rows, and Postgres counts the reader's
  own transaction ID in `xmin`, so the rows of the reading transaction
  itself are read too (`pg_current_xact_id_if_assigned()`). In production
  the readers never write, so that clause matches nothing. Under the SQL
  sandbox each test is one transaction, and the clause is what lets a test
  read back the domain events it recorded while other tests' transactions
  are open.

  The wake-up is best effort, so a reader polls too. `Server` exports this
  module, `Server.DomainEvents.Position` and
  `Server.DomainEvents.StoredEvent` to the web layer, and not the root
  module, so the web layer reads the outbox but never records a domain event
  nor sends a wake-up: `Server.DomainEvents.transact/2` stays with the
  contexts, and announces its commits through
  `Server.DomainEvents.Announcer`, which no other boundary sees.
  """

  import Ecto.Query

  alias Server.DomainEvents.{Announcer, OutboxRow, Position, StoredEvent}
  alias Server.Repo

  # The rows of the Event of the outbox row `candidate` with a lower Event
  # version at a later position: when there is one, `candidate` is early.
  # Once `candidate` is visible that is fixed: every lower version of its
  # Event committed before its transaction advanced the version, so it is
  # visible too, to every reader alike. The outbox's index on the Event
  # and its version (outbox_event_version_index) serves it, with an
  # index-only scan: the index holds each row's position, so the check
  # compares it there. For a row that is not early, nearly every row, the
  # scan walks the index entries of every lower version of the Event, so
  # its cost grows with the Event's version (a few hundred entries to an
  # index page). It reads no table row, except for entries on table pages
  # vacuum has not yet marked all visible, the most recent ones.
  @lower_later """
  SELECT lower.event_version FROM domain_events.outbox AS lower
  WHERE lower.payload_event_id = candidate.payload_event_id
    AND lower.event_version < candidate.event_version
    AND (lower.transaction_id, lower.sequence) > (candidate.transaction_id, candidate.sequence)
  """

  # One statement, so every part of it reads with the same snapshot, and
  # the horizon agrees with the rows read. Each branch of the page is a
  # bound on the (transaction_id, sequence) index, so a read walks at most
  # `limit` rows of each, however many rows the horizon holds back; an OR
  # of the two would be a filter, and walk every held-back row past the
  # position. Whether a committed row past the position waits behind the
  # horizon is one more probe of the same index, stopping at the first
  # such row, rather than another query.
  #
  # The probe starts at the later of the position and the horizon, as one
  # row bound: with the two as separate bounds the index scan starts at
  # the position, and walks every row between it and the horizon, the
  # whole backlog of a reader far behind. When the horizon is past the
  # position's transaction, every row of the horizon's transaction and
  # later is past the position, so the bound starts before the horizon's
  # first row (no sequence is negative); otherwise it is the position
  # itself. Either way it selects the same rows as the two bounds. The
  # sequence is cast in the CASE, its first use in the statement: bare,
  # Postgres would type it as an integer, too small for a bigint.
  #
  # Each row comes with whether it is early (@lower_later), a walk of
  # the outbox's index on the Event and its version over every lower
  # version of the row's Event: a page of n rows about an Event of
  # version v walks about n times v index entries, and a read from the
  # start of the outbox about v squared over two for each Event.
  #
  # The page joins the one row of the horizon, so a read that finds
  # nothing still returns the horizon. The horizon's column is not named
  # xmin: every row has a system column of that name.
  @list_after """
  WITH horizon AS (
    SELECT snapshot_xmin,
      EXISTS (
        SELECT FROM domain_events.outbox
        WHERE (transaction_id, sequence) >
            (GREATEST($1::xid8, snapshot_xmin),
             CASE WHEN snapshot_xmin > $1::xid8 THEN -1 ELSE $2::bigint END)
          AND transaction_id >= snapshot_xmin
          AND transaction_id IS DISTINCT FROM pg_current_xact_id_if_assigned()
      ) AS held_back
    FROM (SELECT pg_snapshot_xmin(pg_current_snapshot()) AS snapshot_xmin) AS snapshot
  ),
  page AS (
    (SELECT * FROM domain_events.outbox
     WHERE (transaction_id, sequence) > ($1::xid8, $2)
       AND transaction_id < pg_snapshot_xmin(pg_current_snapshot())
     ORDER BY transaction_id, sequence
     LIMIT $3)
    UNION ALL
    (SELECT * FROM domain_events.outbox
     WHERE (transaction_id, sequence) > ($1::xid8, $2)
       AND transaction_id = pg_current_xact_id_if_assigned()
     ORDER BY transaction_id, sequence
     LIMIT $3)
  )
  SELECT horizon.snapshot_xmin, horizon.held_back,
    EXISTS (#{@lower_later}) AS early,
    candidate.transaction_id, candidate.sequence, candidate.event_id, candidate.event_version,
    candidate.type, candidate.occurred_at, candidate.payload
  FROM horizon LEFT JOIN page AS candidate ON true
  ORDER BY candidate.transaction_id, candidate.sequence
  LIMIT $3
  """

  @typedoc """
  What a read says of the visibility horizon: `:clear` when no committed
  row past the position waits behind it, `{:held_back, xmin}` when one
  does, with the transaction ID of the horizon (the oldest transaction
  still open on the Postgres cluster when the read ran).
  """
  @type horizon :: :clear | {:held_back, non_neg_integer()}

  @typedoc "The message `subscribe/1` delivers once new domain events are committed."
  @type wake_up :: {__MODULE__, :appended}

  @doc """
  Subscribes the calling process to the wake-up sent once a command has
  committed new domain events: the message
  `{Server.DomainEvents.Feed, :appended}` (`t:wake_up/0`).

  Options:

    * `:pubsub`: the `Phoenix.PubSub` to listen on. Defaults to
      `Server.PubSub`.
  """
  @spec subscribe(keyword()) :: :ok
  def subscribe(opts \\ []), do: Announcer.subscribe(opts)

  @doc """
  The domain events past `position`, in `(transaction_id, sequence)` order, at
  most `limit` of them, and only those past the visibility horizon (see
  the moduledoc), with what the read says of the horizon
  (`t:horizon/0`). Each says whether it is early (`StoredEvent`'s
  `early`): a domain event of the same Event with a lower Event version
  comes after it in this order. Telling that walks, for each domain event
  about an Event, the outbox index's entries of every lower version of
  its Event (see the moduledoc).

  A reader that resumes from the position of the last domain event it
  handled never misses one. Sequences can be missing (a rolled-back append),
  and a reader must not wait for them.

  `{:held_back, xmin}` says that committed rows past `position` wait for
  an older transaction to end: the reader is not at the end of the
  outbox, it is stalled behind `xmin`. It costs the read one more probe
  of the index, in the same statement.
  """
  @spec list_after(Position.t(), pos_integer()) :: {[StoredEvent.t()], horizon()}
  def list_after(%Position{transaction_id: transaction_id, sequence: sequence}, limit) do
    %{columns: [_xmin, _held_back, _early | columns], rows: rows} =
      Repo.query!(@list_after, [transaction_id, sequence, limit])

    [[xmin, held_back? | _first_row] | _more_rows] = rows

    # A read that finds nothing still returns the horizon, on a row
    # without an outbox row.
    events =
      for [_xmin, _held_back, early? | [transaction_id | _rest] = row] <- rows,
          transaction_id != nil,
          do: %{stored_event(Repo.load(OutboxRow, {columns, row})) | early: early?}

    {events, horizon(held_back?, xmin)}
  end

  defp horizon(true, xmin), do: {:held_back, xmin}
  defp horizon(false, _xmin), do: :clear

  @doc """
  Whether the domain event at `position` is early: a domain event of the
  same Event with a lower Event version comes after it in the outbox's
  order. `{:early, event_version, awaited}` gives its Event version and the
  lowest Event version after it, the one awaited; `:in_order` otherwise,
  for a domain event about no Event, and for a position with no row.
  """
  @spec early(Position.t()) :: {:early, pos_integer(), pos_integer()} | :in_order
  def early(%Position{transaction_id: transaction_id, sequence: sequence}) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT candidate.event_version, (#{@lower_later} ORDER BY lower.event_version LIMIT 1)
        FROM domain_events.outbox AS candidate
        WHERE (candidate.transaction_id, candidate.sequence) = ($1::xid8, $2)
        """,
        [transaction_id, sequence]
      )

    case rows do
      [[event_version, awaited]] when awaited != nil -> {:early, event_version, awaited}
      _in_order_or_gone -> :in_order
    end
  end

  @doc """
  The position of the last row in the outbox, in reading order, whether
  past the visibility horizon or not, or `Position.start/0` while the
  outbox is empty.
  """
  @spec last_position() :: Position.t()
  def last_position do
    query =
      from row in OutboxRow,
        order_by: [desc: row.transaction_id, desc: row.sequence],
        limit: 1,
        select: %Position{transaction_id: row.transaction_id, sequence: row.sequence}

    Repo.one(query) || Position.start()
  end

  @doc """
  Whether `position` comes from another database: its transaction ID is
  one this database has not handed out yet, at or above the `xmax` of the
  current snapshot. A restore into a new Postgres cluster, whose
  transaction IDs start low again, or a client of another environment,
  can send one. Every position this database serves is the position of a
  transaction that has ended, so below `xmax`.

  This is a safety net for the case it can see, not a way to detect every
  restore: a position the old database handed out is foreign only while
  this database's IDs have not reached it, so one close to this
  database's `xmax` passes as soon as a few transactions have run, and a
  point-in-time restore of the same cluster rewinds the IDs, leaving
  positions it cannot tell from its own. After a restore the Janus admin
  clears every consumer's checkpoint
  (`Server.Release.reset_consumer_positions/0`) before the bot starts
  again, so it reads from the start.

  The reading transaction's own ID can be at or above `xmax` too, while
  no later transaction has ended, so a position in it is not foreign: as
  in `list_after/2`, this only happens in tests, where the SQL sandbox
  runs each test in one transaction.
  """
  @spec foreign?(Position.t()) :: boolean()
  def foreign?(%Position{transaction_id: transaction_id}) do
    %{rows: [[foreign]]} =
      Repo.query!(
        "SELECT $1::xid8 >= pg_snapshot_xmax(pg_current_snapshot()) " <>
          "AND $1::xid8 IS DISTINCT FROM pg_current_xact_id_if_assigned()",
        [transaction_id]
      )

    foreign
  end

  @doc """
  Whether a read that raised `exception` failed because the database was
  away for a moment, so the same read can succeed later and a reader
  retries it: the pool could not hand out a connection
  (`DBConnection.ConnectionError`), or Postgres answered with a connection
  exception (SQLSTATE class 08) or as it shut down, crashed or started
  (`admin_shutdown`, `crash_shutdown`, `cannot_connect_now`).

  Any other error (a missing table, a missing privilege, a bug) is not
  retried: reading again would fail the same way, so a reader lets it
  raise where it shows.
  """
  @spec retryable?(Exception.t()) :: boolean()
  def retryable?(%DBConnection.ConnectionError{}), do: true

  def retryable?(%Postgrex.Error{postgres: %{pg_code: "08" <> _subclass}}), do: true

  def retryable?(%Postgrex.Error{postgres: %{code: code}}),
    do: code in [:admin_shutdown, :crash_shutdown, :cannot_connect_now]

  def retryable?(_exception), do: false

  defp stored_event(%OutboxRow{} = row) do
    %StoredEvent{
      transaction_id: row.transaction_id,
      sequence: row.sequence,
      event_id: row.event_id,
      event_version: row.event_version,
      type: row.type,
      occurred_at: row.occurred_at,
      payload: row.payload
    }
  end
end
