defmodule ServerWeb.DomainEventStream do
  @moduledoc """
  Serves the outbox as server-sent events, on a connection held open.

  Each domain event goes out as one message: its `id` is the event's
  sequence number in the outbox, its `data` the `DomainEvent` envelope as
  JSON (`ServerWeb.Schemas.DomainEvent`).
  """

  alias Server.DomainEvents
  alias Server.DomainEvents.StoredEvent

  @default_batch_size 100

  @doc """
  Streams the events recorded after `after_sequence` on `conn`.
  """
  @spec serve(Plug.Conn.t(), non_neg_integer(), keyword()) :: Plug.Conn.t()
  def serve(conn, after_sequence, opts) do
    batch_size = Keyword.get(opts, :batch_size, @default_batch_size)
    conn = Plug.Conn.send_chunked(conn, 200)

    {:ok, conn} =
      after_sequence
      |> DomainEvents.list_after(batch_size)
      |> Enum.reduce({:ok, conn}, fn event, {:ok, conn} ->
        Plug.Conn.chunk(conn, message(event))
      end)

    receive do
      :stop -> conn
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
