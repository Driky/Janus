defmodule ServerWeb.Schemas.DatePollBallot do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DatePollBallotAnswer
  alias ServerWeb.Schemas.DatePollValues

  OpenApiSpex.schema(
    %{
      title: "DatePollBallot",
      description:
        "One Person's ballot in a date poll, their availability: one answer for every date option of the poll. A poll holds one per Person who voted, replaced whole by each vote. Ballots are public to everyone who may see the event.",
      type: :object,
      properties: %{
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the Person whose ballot this is."
        },
        counted: %Schema{
          type: :boolean,
          description:
            "Whether the tally counts the ballot: true while its Person is on the event's roster (Interested or Going). One who declined or withdrew keeps their ballot, uncounted, and it is counted again if they come back while the poll is open. Closing the poll freezes it: a closed poll answers what was counted when it closed, whatever the roster became since."
        },
        answers: %Schema{
          type: :array,
          items: DatePollBallotAnswer,
          minItems: DatePollValues.min_options(),
          maxItems: DatePollValues.max_options(),
          description:
            "The Person's answer to every date option of the poll, each exactly once, in the order of the poll's options."
        }
      },
      required: [:person_id, :counted, :answers],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
