defmodule ServerWeb.Schemas.SaveConsumerPositionRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "SaveConsumerPositionRequest",
      description:
        "The checkpoint a consumer of the domain event stream saves: the position of the last message it dealt with.",
      type: :object,
      properties: %{
        position: %Schema{
          type: :string,
          description:
            "The opaque position token, the id of the last message the consumer dealt with, as the stream sent it."
        }
      },
      required: [:position],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
