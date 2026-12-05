defmodule ServerWeb.DomainEventStream do
  @moduledoc """
  Serves the outbox as server-sent events, on a connection held open.

  Each domain event goes out as one message: its `id` is the event's
  sequence number in the outbox, its `data` the `DomainEvent` envelope as
  JSON (`ServerWeb.Schemas.DomainEvent`).
  """

  require Logger

  alias Server.DomainEvents
  alias Server.DomainEvents.StoredEvent
  alias ServerWeb.Schemas.DomainEvent

  @default_batch_size 100
  # How often the stream reads the outbox when no wake-up came, in ms.
  @default_poll_interval 5_000
  # How long a generic SSE client waits before it reconnects, in ms.
  @default_retry 3_000

  @doc """
  Streams the events recorded after `after_sequence` on `conn`.
  """
  @spec serve(Plug.Conn.t(), non_neg_integer(), keyword()) :: Plug.Conn.t()
  def serve(conn, after_sequence, opts) do
    batch_size = Keyword.get(opts, :batch_size, @default_batch_size)
    retry = Keyword.get(opts, :retry, @default_retry)

    # Before the first read, so an event committed between that read and
    # the subscription still wakes the stream.
    :ok = DomainEvents.subscribe(Keyword.take(opts, [:pubsub]))

    conn =
      conn
      |> Plug.Conn.put_resp_content_type("text/event-stream", nil)
      # no-transform also keeps Bandit from compressing the stream, which
      # would hold messages back until a compressed block fills.
      |> Plug.Conn.put_resp_header("cache-control", "no-cache, no-transform")
      # Asks a buffering proxy (nginx, and Traefik plugins that honour it)
      # to pass each chunk on at once.
      |> Plug.Conn.put_resp_header("x-accel-buffering", "no")
      |> Plug.Conn.send_chunked(200)

    {:ok, conn} = Plug.Conn.chunk(conn, ["retry: ", Integer.to_string(retry), "\n\n"])

    poll_interval = Keyword.get(opts, :poll_interval, @default_poll_interval)
    {:ok, conn, last_sequence} = catch_up(conn, after_sequence, batch_size)
    loop(conn, last_sequence, batch_size, poll_interval)
  end

  # Reads on every wake-up, and polls when none came for a poll interval:
  # a wake-up is best effort, the poll is what makes the stream durable.
  defp loop(conn, after_sequence, batch_size, poll_interval) do
    receive do
      {DomainEvents, :appended} ->
        {:ok, conn, last_sequence} = catch_up(conn, after_sequence, batch_size)
        loop(conn, last_sequence, batch_size, poll_interval)
    after
      poll_interval ->
        {:ok, conn, last_sequence} = catch_up(conn, after_sequence, batch_size)
        loop(conn, last_sequence, batch_size, poll_interval)
    end
  end

  # Sends every event after `after_sequence`, a batch at a time, until a
  # batch comes back short: the stream never loads a backlog whole, and holds
  # a database connection only for one batch's query.
  defp catch_up(conn, after_sequence, batch_size) do
    events = DomainEvents.list_after(after_sequence, batch_size)

    case Enum.reduce(events, {:ok, conn}, fn event, {:ok, conn} -> send_event(conn, event) end) do
      {:ok, conn} when length(events) < batch_size ->
        {:ok, conn, last_sequence(events, after_sequence)}

      {:ok, conn} ->
        catch_up(conn, last_sequence(events, after_sequence), batch_size)
    end
  end

  defp last_sequence([], after_sequence), do: after_sequence
  defp last_sequence(events, _after_sequence), do: List.last(events).sequence

  # A row whose type has no DomainEvent variant would be an event no client
  # can decode: it is logged and passed over, never sent, and the stream
  # moves on. Its payload stays out of the log.
  defp send_event(conn, %StoredEvent{} = event) do
    if event.type in DomainEvent.types() do
      Plug.Conn.chunk(conn, message(event))
    else
      Logger.warning(
        "skipped domain event #{event.event_id} at sequence #{event.sequence}: " <>
          "its type #{event.type} has no DomainEvent variant"
      )

      {:ok, conn}
    end
  end

  defp message(%StoredEvent{} = event) do
    envelope = %{
      type: event.type,
      id: event.event_id,
      occurred_at: DateTime.to_iso8601(event.occurred_at),
      data: event.payload
    }

    ["id: ", Integer.to_string(event.sequence), "\ndata: ", JSON.encode!(envelope), "\n\n"]
  end
end
