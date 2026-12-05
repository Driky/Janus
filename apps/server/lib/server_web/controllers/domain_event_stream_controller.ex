defmodule ServerWeb.DomainEventStreamController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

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
          "The sequence number of the last event the client handled, as an SSE client sends it when it reconnects: the stream resumes after it. Without it, the stream starts from the first event the server still holds, so a client without a stored position sees every event again (delivery is at least once). Decimal digits only, at most 9223372036854775807.",
        schema: %Schema{type: :string, pattern: "^[0-9]+$"}
      ]
    ],
    responses: [
      ok:
        {"A `text/event-stream` that stays open. It starts with a `retry` field. Each message's `id` is the event's sequence number in the server's outbox, the value to send back as `Last-Event-ID`, and its `data` is one `DomainEvent` envelope as JSON; messages have no `event` field, so the envelope's `type` tells them apart. Comments (`: keep-alive`) arrive when the stream is quiet; a client ignores them. Event types the client does not know yet are skipped, since the server deploys first.",
         "text/event-stream", DomainEvent}
    ]

  def stream(conn, _params) do
    send_resp(conn, :not_implemented, "")
  end
end
