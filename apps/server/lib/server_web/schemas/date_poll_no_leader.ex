defmodule ServerWeb.Schemas.DatePollNoLeader do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # A struct, so that casting a leader shows which variant it resolved to.
  OpenApiSpex.schema(
    %{
      title: "DatePollNoLeader",
      description:
        "No date option leads the tally: no counted ballot is available for any, a poll with no ballot included. Never auto-accepted: it goes to the organizers.",
      type: :object,
      properties: %{
        kind: %Schema{
          type: :string,
          enum: ["none"],
          description: "Always none for this one."
        }
      },
      required: [:kind],
      additionalProperties: false
    },
    derive?: false
  )
end
