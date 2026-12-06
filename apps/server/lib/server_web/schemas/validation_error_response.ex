defmodule ServerWeb.Schemas.ValidationErrorResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # The body ServerWeb.RenderValidationErrors renders for a 422.
  OpenApiSpex.schema(
    %{
      title: "ValidationErrorResponse",
      description: "Why the server refused the request's body or parameters, field by field.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "The status's reason."},
            fields: %Schema{
              type: :array,
              description: "One entry per refused field.",
              items: %Schema{
                type: :object,
                properties: %{
                  pointer: %Schema{
                    type: :string,
                    description:
                      "The JSON pointer to the field in the body, such as /display_name; / for the request as a whole. A refused path or query parameter gets / and its name, such as /discord_server_id or /acting_person_id."
                  },
                  message: %Schema{type: :string, description: "Why the field was refused."}
                },
                required: [:pointer, :message],
                additionalProperties: false
              }
            }
          },
          required: [:detail, :fields],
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
