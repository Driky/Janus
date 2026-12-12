defmodule Server.DomainEvents do
  @moduledoc """
  Records the domain events of a command in the outbox, in the same
  transaction as the command's state change.

  A platform boundary beside `Server.Repo`, not a bounded context. A context
  lists it in its root's `deps`, so its Infrastructure layer can run its
  commands through `transact/2`, implement `Server.DomainEvents.Contract`
  for its domain events and write `Server.DomainEvents.Handler` modules.

  The outbox (`domain_events.outbox`) is the durable record of every domain
  event: durable consumers, such as the domain event stream the bot reads
  (`ServerWeb.DomainEventStream`) and those that run in the server
  (`Server.DomainEvents.Consumer`, whose handlers implement
  `Server.DomainEvents.ConsumerHandler`), read it through
  `Server.DomainEvents.Feed`, which `transact/2` wakes once a command has
  committed new domain events. Each consumer saves its checkpoint, the
  position of the last row it dealt with, in
  `domain_events.consumer_positions`
  (`Server.DomainEvents.ConsumerPositions`), so that it resumes after it
  once it restarts, and `Server.DomainEvents.Retention` deletes the rows
  past the retention window that every consumer with a checkpoint has read.
  A consumer whose stream process crashes on one stream message reports it
  (`Server.DomainEvents.StreamCrashes`), and at the third crash in a row
  there the server parks it (`Server.DomainEvents.ParkedStreamMessages`), so
  the consumer moves past it, for a Janus admin to replay or dismiss. The
  in-process handlers of `Server.DomainEvents.Bus` are best effort: they run
  after the commit, the command's process waits for them (so they add to its
  latency), and they are lost if the node dies between the commit and the
  dispatch.
  """

  use Boundary,
    deps: [Server.Repo],
    exports: [
      ClaimedReplay,
      Consumer,
      ConsumerHandler,
      ConsumerPositions,
      Contract,
      Feed,
      FrozenEventRow,
      FrozenEvents,
      Handler,
      OneTimeEffects,
      ParkedStreamMessageRow,
      ParkedStreamMessages,
      Position,
      Published,
      StoredEvent,
      StreamCrashes,
      VersionedDomainEvent
    ]

  require Logger

  alias Server.DomainEvents.{Announcer, Bus, Outbox, Published}
  alias Server.Repo

  # Emitted once per wake-up that failed; ServerWeb.Telemetry counts it.
  @wake_failure_event [:server, :domain_events, :wake, :failure]

  @typedoc "A command's work: its result and the domain events it recorded, or a business error."
  @type work(result, reason) :: (-> {:ok, result, [struct()]} | {:error, reason})

  @doc """
  Runs a command's `work` in one transaction and records its domain events.

  When `work` returns `{:ok, result, events}`, one outbox row per domain
  event is appended, in list order, in the same transaction, which then
  commits. A domain event about an Event (one whose payload names an
  `event_id`) comes as a `Server.DomainEvents.VersionedDomainEvent`, with
  the Event version the command advanced the Event to, which its row
  carries; one that comes without it, or a domain event about no Event
  that comes with one, raises `ArgumentError`, so the command rolls back. Once it has committed, the published domain events go to the
  in-process handlers, and `transact/2` returns them with the result, so the
  command can use their identity (the envelope IDs, for example). Nothing
  that goes wrong in the dispatch, not even a dispatch that cannot run at
  all, fails a command that has committed: `Server.DomainEvents.Bus` logs it
  instead.

  When `work` returns `{:error, reason}`, the transaction rolls back,
  nothing is dispatched and `transact/2` returns `{:error, reason}`. When it
  raises, throws or exits, the transaction rolls back, nothing is
  dispatched and the failure goes on to the caller: that is a bug, not a
  business error. So does a domain event that cannot be recorded (one with no
  `Server.DomainEvents.Contract` implementation, or a payload that does not
  encode to JSON): the state change never commits without its outbox row.

  It raises `ArgumentError` when called inside a transaction: the outer
  transaction could still roll back after the handlers ran, so "after
  commit" would not hold. (The SQL sandbox of the tests wraps each test in
  a transaction of its own that `Repo.in_transaction?/0` does not report.)

  Options:

    * `:bus`: the `Server.DomainEvents.Bus` to dispatch to. Defaults to
      the application's bus, which `Server.Application` starts.
    * `:pubsub`: the `Phoenix.PubSub` to wake the readers of
      `Server.DomainEvents.Feed` on. Defaults to `Server.PubSub`.
  """
  @spec transact(work(result, reason), keyword()) ::
          {:ok, result, [Published.t()]} | {:error, reason}
        when result: term(), reason: term()
  def transact(work, opts \\ []) when is_function(work, 0) do
    if Repo.in_transaction?() do
      raise ArgumentError,
            "Server.DomainEvents.transact/2 cannot run inside a transaction: the outer " <>
              "transaction could still roll back after the domain events were dispatched"
    end

    bus = Keyword.get_lazy(opts, :bus, &Bus.fetch/0)
    feed_opts = Keyword.take(opts, [:pubsub])

    case Repo.transact(fn -> record(work) end) do
      {:ok, {result, published}} ->
        :ok = wake(feed_opts, published)
        :ok = Bus.dispatch(bus, published)
        {:ok, result, published}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Adopts the rows a restore brought from another database, and returns how
  many rows it moved.

  Backups are `pg_dump` dumps, and a restore into a new Postgres cluster
  keeps the old cluster's transaction IDs on the outbox rows, while the new
  cluster's IDs start low again. Those rows would sit behind the
  visibility horizon until the new cluster's IDs pass them, possibly
  millions of transactions later, and the rows recorded meanwhile would
  sort before them. So when any row's transaction ID is one this database
  has not handed out yet, every row moves into transaction 0, in one
  statement: all of them are committed, they keep their order by sequence
  within transaction 0, and they come before anything this database
  records. A warning names how many rows moved. After a fold, a fresh read
  sees the restored rows in sequence order, which can differ from the
  order they were first served in across transactions; the rows of one
  transaction keep their order.

  When no row comes from another database, it changes nothing, so it is
  safe to run at every start: `Server.Release.migrate/0` runs it after the
  migrations. A restore done any other way (a development `mix ecto`
  flow) needs it run by hand, with `bin/server eval` or `mix run -e`.

  The fold reorders the restored history against every position the old
  database handed out with a transaction ID above 0, so a reader resuming
  from one would skip the restored rows it had not read yet: when it moves
  rows, it also clears every consumer's checkpoint, in the same
  transaction, and its warning names the consumers it cleared. It is what
  makes a restored outbox readable at all, not what keeps a reader from
  skipping domain events, though: it sees only rows whose transaction ID this
  database has not reached, which a point-in-time restore of the same
  cluster never leaves, and a bot still running holds its position in
  memory, which it saves again. So a restore stops the bot first, and
  clears every checkpoint with `Server.Release.reset_consumer_positions/0`
  before the bot starts again, which then reads from the start of the
  outbox (see "Backups and restore" in the server's README).
  """
  @spec adopt_restored_rows() :: non_neg_integer()
  defdelegate adopt_restored_rows, to: Outbox

  # Best effort, after the commit: a reader also polls the outbox, so a
  # lost wake-up only delays it. Whatever goes wrong here (the PubSub
  # restarting, for example) is logged and never reaches the command, which
  # has committed.
  defp wake(_feed_opts, []), do: :ok

  defp wake(feed_opts, published) do
    case Announcer.announce(feed_opts) do
      :ok -> :ok
      {:error, reason} -> report_wake_failure(published, inspect(reason))
    end
  catch
    kind, reason -> report_wake_failure(published, Exception.format_banner(kind, reason))
  end

  defp report_wake_failure(published, reason) do
    events =
      Enum.map_join(published, ", ", &Published.describe/1)

    Logger.warning(
      "domain events wake-up failed after #{events}: #{reason}. " <>
        "Readers of the outbox find them at their next poll."
    )

    :telemetry.execute(@wake_failure_event, %{count: 1}, %{
      events: Enum.map(published, &Published.metadata/1),
      reason: reason
    })
  end

  # Repo.transact/1 rolls back when this returns {:error, reason}.
  defp record(work) do
    case work.() do
      {:ok, result, events} -> {:ok, {result, Outbox.append(events)}}
      {:error, reason} -> {:error, reason}
    end
  end
end
