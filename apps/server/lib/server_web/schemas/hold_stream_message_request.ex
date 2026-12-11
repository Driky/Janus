defmodule ServerWeb.Schemas.HoldStreamMessageRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.StreamPosition

  OpenApiSpex.schema(
    %{
      title: "HoldStreamMessageRequest",
      description:
        "A stream message about an Event the consumer knows is frozen, or the stream sent as `event: held`: the consumer asks the server to hold it back behind the Event's head rather than handle it.",
      type: :object,
      properties: %{
        position: %Schema{
          type: :string,
          pattern: StreamPosition.pattern(),
          description:
            "The opaque position token of the stream message to hold back, as the stream sent it as the message's id, read as the stream reads Last-Event-ID."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The Event the stream message is about (its EventId), as its envelope's event_id names it."
        }
      },
      required: [:position, :event_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
