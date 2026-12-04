defmodule ServerWeb.Schemas.PingResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "PingResponse",
      description: "The server's answer to a ping.",
      type: :object,
      properties: %{
        message: %Schema{type: :string, enum: ["pong"], description: "Always pong."}
      },
      required: [:message],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
