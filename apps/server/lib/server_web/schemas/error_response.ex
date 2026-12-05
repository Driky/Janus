defmodule ServerWeb.Schemas.ErrorResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # The body ServerWeb.ErrorJSON renders for every error status.
  OpenApiSpex.schema(
    %{
      title: "ErrorResponse",
      description: "Why the server refused or failed a request.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{
              type: :string,
              description:
                "Why: the status's reason, such as Unauthorized, or what was wrong with the request."
            }
          },
          required: [:detail],
          additionalProperties: false
        }
      },
      required: [:errors],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
