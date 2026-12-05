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
  # How long the stream may stay quiet before it sends a keep-alive, in ms.
  @default_keep_alive_interval 15_000
  # How long a generic SSE client waits before it reconnects, in ms.
  @default_retry 3_000

  @keep_alive ": keep-alive\n\n"

  @doc """
  Streams the events recorded after `after_sequence` on `conn`.
  """
  @spec serve(Plug.Conn.t(), non_neg_integer(), keyword()) :: Plug.Conn.t()
  def serve(conn, after_sequence, opts) do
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

    state = %{
      conn: conn,
      after_sequence: after_sequence,
      batch_size: Keyword.get(opts, :batch_size, @default_batch_size),
      poll_interval: Keyword.get(opts, :poll_interval, @default_poll_interval),
      keep_alive_interval: Keyword.get(opts, :keep_alive_interval, @default_keep_alive_interval),
      next_poll_at: nil,
      last_sent_at: nil
    }

    with {:ok, state} <- write(state, ["retry: ", Integer.to_string(retry), "\n\n"]),
         {:ok, state} <- read(state) do
      loop(state)
    end
  end

  # Reads on every wake-up, and polls when none came for a poll interval:
  # a wake-up is best effort, the poll is what makes the stream durable.
  # Sends a keep-alive whenever nothing was sent for the keep-alive interval.
  defp loop(state) do
    receive do
      {DomainEvents, :appended} ->
        with {:ok, state} <- read(state), do: loop(state)
    after
      wait(state) ->
        with {:ok, state} <- poll_if_due(state),
             {:ok, state} <- keep_alive_if_due(state),
             do: loop(state)
    end
  end

  # Until the first of the next poll and the next keep-alive.
  defp wait(state) do
    keep_alive_at = state.last_sent_at + state.keep_alive_interval
    max(min(state.next_poll_at, keep_alive_at) - now(), 0)
  end

  defp poll_if_due(state) do
    if now() >= state.next_poll_at, do: read(state), else: {:ok, state}
  end

  defp keep_alive_if_due(state) do
    if now() >= state.last_sent_at + state.keep_alive_interval,
      do: write(state, @keep_alive),
      else: {:ok, state}
  end

  # Sends every event after the last one read, and schedules the next poll.
  defp read(state) do
    with {:ok, state} <- catch_up(state),
         do: {:ok, %{state | next_poll_at: now() + state.poll_interval}}
  end

  # Sends every event after `after_sequence`, a batch at a time, until a
  # batch comes back short: the stream never loads a backlog whole, and holds
  # a database connection only for one batch's query.
  defp catch_up(state) do
    events = DomainEvents.list_after(state.after_sequence, state.batch_size)

    sent =
      Enum.reduce_while(events, {:ok, state}, fn event, {:ok, state} ->
        case send_event(state, event) do
          {:ok, state} -> {:cont, {:ok, state}}
          %Plug.Conn{} = conn -> {:halt, conn}
        end
      end)

    with {:ok, state} <- sent do
      state = %{state | after_sequence: last_sequence(events, state.after_sequence)}
      if length(events) < state.batch_size, do: {:ok, state}, else: catch_up(state)
    end
  end

  # A write that fails means the client has gone (it closed the connection,
  # or a proxy did): the stream ends, and returns the conn for the plug to
  # return. That is routine, so it is logged at info only.
  defp write(state, data) do
    case Plug.Conn.chunk(state.conn, data) do
      {:ok, conn} ->
        {:ok, %{state | conn: conn, last_sent_at: now()}}

      {:error, reason} ->
        Logger.info(
          "domain event stream ended after sequence #{state.after_sequence}: " <>
            "the client has gone (#{inspect(reason)})"
        )

        state.conn
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp last_sequence([], after_sequence), do: after_sequence
  defp last_sequence(events, _after_sequence), do: List.last(events).sequence

  # A row whose type has no DomainEvent variant would be an event no client
  # can decode: it is logged and passed over, never sent, and the stream
  # moves on. Its payload stays out of the log.
  defp send_event(state, %StoredEvent{} = event) do
    if event.type in DomainEvent.types() do
      write(state, message(event))
    else
      Logger.warning(
        "skipped domain event #{event.event_id} at sequence #{event.sequence}: " <>
          "its type #{event.type} has no DomainEvent variant"
      )

      {:ok, state}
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
