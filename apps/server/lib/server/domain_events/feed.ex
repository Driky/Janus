defmodule Server.DomainEvents.Feed do
  @moduledoc """
  The read side of the outbox, for its durable consumers, such as the event
  stream the bot reads (`ServerWeb.DomainEventStream`): `list_after/2`
  reads the events by sequence number, and `subscribe/1` wakes a reader
  once a command has committed new events.

  The wake-up is best effort, so a reader polls too. `Server` exports this
  module and `Server.DomainEvents.StoredEvent` to the web layer, and not
  the root module, so the web layer reads the outbox but never records an
  event: `Server.DomainEvents.transact/2` stays with the contexts, and
  announces its commits through `announce/1`.
  """

  import Ecto.Query

  alias Server.DomainEvents.{OutboxRow, StoredEvent}
  alias Server.Repo

  # Where announce/1 wakes readers, and subscribe/1 listens.
  @pubsub Server.PubSub
  @topic "domain_events:appended"

  @typedoc "The message `subscribe/1` delivers once a command has committed new events."
  @type wake_up :: {__MODULE__, :appended}

  @doc """
  Subscribes the calling process to the wake-up sent once a command has
  committed new events: the message `{Server.DomainEvents.Feed, :appended}`
  (`t:wake_up/0`).

  Options:

    * `:pubsub`: the `Phoenix.PubSub` to listen on. Defaults to
      `Server.PubSub`.
  """
  @spec subscribe(keyword()) :: :ok
  def subscribe(opts \\ []) do
    :ok = Phoenix.PubSub.subscribe(pubsub(opts), @topic)
  end

  @doc """
  Wakes the subscribers: `Server.DomainEvents.transact/2` calls it once a
  command that recorded events has committed. It returns what
  `Phoenix.PubSub.broadcast/3` returns, and may raise or exit when the
  PubSub is down; the caller contains that, since the command has
  committed.

  Options:

    * `:pubsub`: the `Phoenix.PubSub` to wake subscribers on. Defaults to
      `Server.PubSub`.
  """
  @spec announce(keyword()) :: :ok | {:error, term()}
  def announce(opts \\ []) do
    Phoenix.PubSub.broadcast(pubsub(opts), @topic, {__MODULE__, :appended})
  end

  @doc """
  The events the outbox recorded after `sequence`, in sequence order, at
  most `limit` of them.

  It only sees committed rows, and appends become visible in sequence
  order, so a reader that resumes after the last sequence it handled never
  misses an event. Numbers can be missing (a rolled-back append), and a
  reader must not wait for them.
  """
  @spec list_after(non_neg_integer(), pos_integer()) :: [StoredEvent.t()]
  def list_after(sequence, limit) do
    query =
      from row in OutboxRow,
        where: row.sequence > ^sequence,
        order_by: row.sequence,
        limit: ^limit

    query
    |> Repo.all()
    |> Enum.map(&stored_event/1)
  end

  @doc """
  The highest sequence number in the outbox: the position of the last
  event recorded, or 0 while the outbox is empty.
  """
  @spec last_sequence() :: non_neg_integer()
  def last_sequence, do: Repo.aggregate(OutboxRow, :max, :sequence) || 0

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
      sequence: row.sequence,
      event_id: row.event_id,
      type: row.type,
      occurred_at: row.occurred_at,
      payload: row.payload
    }
  end

  defp pubsub(opts), do: Keyword.get(opts, :pubsub, @pubsub)
end
