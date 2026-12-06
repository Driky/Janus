defmodule ServerWeb.Schemas.StreamCrashResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "StreamCrashResponse",
      description:
        "What the server made of a crash a consumer reported: how many crashes in a row it counted at that position, and whether that parked the stream message there.",
      type: :object,
      properties: %{
        consumer: %Schema{
          type: :string,
          description: "The consumer, named after its API client, such as bot."
        },
        position: %Schema{
          type: :string,
          description: "The opaque position token of the stream message the consumer crashed on."
        },
        crashes: %Schema{
          type: :integer,
          minimum: 1,
          description: "How many times in a row the consumer crashed at that position."
        },
        parked: %Schema{
          type: :boolean,
          description:
            "Whether this crash parked the stream message: the server then saved the consumer's checkpoint at its position, so the consumer resumes after it, and a Janus admin lists, replays or dismisses it."
        }
      },
      required: [:consumer, :position, :crashes, :parked],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
