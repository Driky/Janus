defmodule ServerWeb.DomainEventStreamController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.Position
  alias ServerWeb.{DomainEventStream, StreamPosition}
  alias ServerWeb.Schemas.{DomainEvent, ErrorResponse}

  operation :stream,
    operation_id: "streamDomainEvents",
    summary: "Stream the domain events the server publishes, as server-sent events",
    description:
      "Holds the connection open and sends every domain event recorded after the `Last-Event-ID` header, in order, then each new one as it is recorded. OpenAPI 3.0 cannot describe a stream of messages, so the `200` response gives the schema of one message's `data`.",
    parameters: [
      "Last-Event-ID": [
        in: :header,
        required: false,
        description:
          "The sequence number of the last event the client handled, as an SSE client sends it when it reconnects: the stream resumes after it. Without it, or empty (as some SSE libraries send it on their first connect), the stream starts from the first event the server still holds, so a client without a stored position sees every event again (delivery is at least once). Decimal digits only, at most 9223372036854775807; anything else gets `400`.",
        schema: %Schema{type: :string, pattern: "^[0-9]*$"}
      ]
    ],
    responses: [
      ok:
        {"A `text/event-stream` that stays open. It starts with a `retry` field. Each message's `id` is the event's sequence number in the server's outbox, the value to send back as `Last-Event-ID`, and its `data` is one `DomainEvent` envelope as JSON; messages have no `event` field, so the envelope's `type` tells them apart. Comments (`: keep-alive`) arrive when the stream is quiet; a client ignores them. The server never sends an outbox event whose type has no `DomainEvent` variant; after such events it may send a message with an `id` and no `data`, which carries no event and only moves the client's `Last-Event-ID` past them. A client skips the variants newer than its generated code, since the server deploys first.",
         "text/event-stream", DomainEvent},
      bad_request:
        {"The Last-Event-ID header is not one sequence number: the stream does not start, rather than start from a position the client did not ask for",
         "application/json", ErrorResponse}
    ]

  def stream(conn, _params) do
    case last_event_id(conn) do
      {:ok, position} ->
        DomainEventStream.serve(conn, position, stream_options())

      :error ->
        conn
        |> put_status(:bad_request)
        |> json(%{
          errors: %{
            detail:
              "Last-Event-ID must be one position the stream sent: " <>
                "<transaction>-<sequence>, in decimal digits"
          }
        })
    end
  end

  # The poll and keep-alive intervals, which config/test.exs shortens.
  defp stream_options, do: Application.get_env(:janus_server, DomainEventStream, [])

  # Absent or empty, the stream starts from the beginning of the outbox.
  # Some SSE libraries send the header empty on their first connect, and an
  # empty last event ID is no position.
  defp last_event_id(conn) do
    case get_req_header(conn, "last-event-id") do
      [] -> {:ok, Position.start()}
      [""] -> {:ok, Position.start()}
      [value] -> StreamPosition.parse(value)
      _several -> :error
    end
  end
end
