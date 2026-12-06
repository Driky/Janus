defmodule ServerWeb.Schemas.SaveConsumerPositionRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.StreamPosition

  OpenApiSpex.schema(
    %{
      title: "SaveConsumerPositionRequest",
      description:
        "The checkpoint a consumer of the domain event stream saves: the position of the last message it dealt with.",
      type: :object,
      properties: %{
        position: %Schema{
          type: :string,
          pattern: StreamPosition.pattern(),
          description:
            "The opaque position token, the id of the last message the consumer dealt with, as the stream sent it, read as the stream reads Last-Event-ID: <transaction>-<sequence> in decimal digits (the transaction at most 18446744073709551615, the sequence at most 9223372036854775807), or a bare sequence an earlier server sent."
        }
      },
      required: [:position],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
