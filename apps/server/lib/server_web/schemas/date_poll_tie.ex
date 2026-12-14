defmodule ServerWeb.Schemas.DatePollTie do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # A struct, so that casting a leader shows which variant it resolved to.
  OpenApiSpex.schema(
    %{
      title: "DatePollTie",
      description:
        "Two or more date options lead the tally, equal on both counts: as many participants available, and as many yes. A tie is never auto-accepted: it goes to the organizers.",
      type: :object,
      properties: %{
        kind: %Schema{
          type: :string,
          enum: ["tie"],
          description: "Always tie for this one."
        },
        option_ids: %Schema{
          type: :array,
          items: %Schema{type: :string, format: :uuid},
          minItems: 2,
          maxItems: 25,
          description: "The date options tied, in the order of the poll's options."
        }
      },
      required: [:kind, :option_ids],
      additionalProperties: false
    },
    derive?: false
  )
end
