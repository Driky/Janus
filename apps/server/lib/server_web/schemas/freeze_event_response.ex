defmodule ServerWeb.Schemas.FreezeEventResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "FreezeEventResponse",
      description:
        "The Event is frozen for the consumer: the stream message is held back as the first of the Event's, the server saved the consumer's checkpoint at its position, and it retries it with a growing delay.",
      type: :object,
      properties: %{
        consumer: %Schema{
          type: :string,
          description: "The consumer, named after its API client, such as bot."
        },
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The frozen Event (its EventId)."
        },
        position: %Schema{
          type: :string,
          description: "The opaque position token of the stream message held back."
        },
        frozen_at: %Schema{
          type: :string,
          format: :"date-time",
          description:
            "When the Event froze for the consumer: earlier than now when it was frozen already, as when two consumers of a deploy both freeze it."
        }
      },
      required: [:consumer, :event_id, :position, :frozen_at],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
