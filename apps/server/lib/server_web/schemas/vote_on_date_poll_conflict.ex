defmodule ServerWeb.Schemas.VoteOnDatePollConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # voteOnDatePoll's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by. The reasons are checked in the order listed.
  OpenApiSpex.schema(
    %{
      title: "VoteOnDatePollConflict",
      description:
        "Why the vote was not taken, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: [
                "not_published",
                "no_longer_open",
                "no_poll",
                "poll_closed",
                "not_on_roster"
              ],
              description:
                "not_published: the event is a draft. no_longer_open: the event took place, is settling up, done or cancelled. no_poll: no date poll was ever opened on the event, such as one gauging interest. poll_closed: the event's current poll is closed, the event still picking a date or scheduled since. not_on_roster: the acting Person is not on the event's roster (no participation, Declined or Withdrawn): only a participant Interested or Going votes, so they declare interest first (declareInterest)."
            }
          },
          required: [:detail, :reason],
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
