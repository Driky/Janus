defmodule ServerWeb.Schemas.DatePollBallotAnswer do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DatePollBallotAnswer",
      description:
        "One Person's answer to one date option of a date poll: part of their ballot, as read (DatePoll) and as cast (voteOnDatePoll).",
      type: :object,
      properties: %{
        option_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date option answered, one of the poll's."
        },
        answer: %Schema{
          type: :string,
          enum: ["yes", "if_needed", "no"],
          description:
            "yes: the Person can make it. if_needed: they would rather not, but can; given in the web grid only. no: they cannot. A Person who answered yes or if_needed is available for the date option."
        }
      },
      required: [:option_id, :answer],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
