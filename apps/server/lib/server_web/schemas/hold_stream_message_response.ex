defmodule ServerWeb.Schemas.HoldStreamMessageResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "HoldStreamMessageResponse",
      description: "What the server made of a stream message the consumer asked it to hold back.",
      type: :object,
      properties: %{
        consumer: %Schema{
          type: :string,
          description: "The consumer, named after its API client, such as bot."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The Event the stream message is about (its EventId)."
        },
        position: %Schema{
          type: :string,
          description: "The opaque position token of the stream message."
        },
        outcome: %Schema{
          type: :string,
          enum: ["held", "not_frozen"],
          description:
            "held: the Event is frozen for the consumer, or the stream message is early and the server froze the Event for order, so the stream message is held back behind its head and the server saved the consumer's checkpoint at its position; the consumer does not handle it and does not save its position again. not_frozen: the Event is not frozen for the consumer (it resumed meanwhile) and the stream message is not early, so nothing changed; the consumer handles the stream message as any other, and forgets the Event was frozen."
        }
      },
      required: [:consumer, :event_id, :position, :outcome],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
