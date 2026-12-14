defmodule ServerWeb.Schemas.DatePollClearLeader do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # A struct, so that casting a leader shows which variant it resolved to.
  OpenApiSpex.schema(
    %{
      title: "DatePollClearLeader",
      description:
        "One date option leads the tally alone: the most participants available (yes or if needed) among the counted ballots, and, between date options equal on that, the most yes.",
      type: :object,
      properties: %{
        kind: %Schema{
          type: :string,
          enum: ["clear_leader"],
          description: "Always clear_leader for this one."
        },
        option_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date option that leads, one of the poll's."
        }
      },
      required: [:kind, :option_id],
      additionalProperties: false
    },
    derive?: false
  )
end
