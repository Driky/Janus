defmodule ServerWeb.Schemas.ConsumerPositionResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ConsumerPositionResponse",
      description:
        "The checkpoint a consumer of the domain event stream saved: the position of the last message it dealt with.",
      type: :object,
      properties: %{
        consumer: %Schema{
          type: :string,
          description: "The consumer, named after its API client, such as bot."
        },
        position: %Schema{
          type: :string,
          description:
            "The opaque position token the consumer saved, as the stream sent it as a message's id, to send back as Last-Event-ID. Absent when the consumer saved none, or its checkpoint was reset: it then reads the stream from the start."
        }
      },
      required: [:consumer],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
