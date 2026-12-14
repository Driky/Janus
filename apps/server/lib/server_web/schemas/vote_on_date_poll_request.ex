defmodule ServerWeb.Schemas.VoteOnDatePollRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DatePollBallotAnswer
  alias ServerWeb.Schemas.DatePollValues

  OpenApiSpex.schema(
    %{
      title: "VoteOnDatePollRequest",
      description:
        "The Person voting on an event's current date poll, and their whole ballot: one answer for every date option of the poll. It replaces the ballot they cast before, if any, whole.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person voting (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        answers: %Schema{
          type: :array,
          items: DatePollBallotAnswer,
          minItems: DatePollValues.min_options(),
          maxItems: DatePollValues.max_options(),
          description:
            "One answer, yes, if_needed or no, for every date option of the poll, each exactly once, in any order. Discord's dropdown gives yes for a date option selected and no for the others, none selected being no to every one, which counts as having voted. A date option that is not one of the current poll's, or one answered twice, is refused with a 422 naming its /answers/{index}/option_id; a ballot that leaves out a date option of the poll, with a 422 naming /answers."
        }
      },
      required: [:acting_person_id, :answers],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
