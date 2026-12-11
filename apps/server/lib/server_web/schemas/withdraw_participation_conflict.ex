defmodule ServerWeb.Schemas.WithdrawParticipationConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # withdrawParticipation's 409 only: the ErrorResponse's shape, plus a
  # reason a client tells the conflicts apart by. Every other operation
  # keeps the ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "WithdrawParticipationConflict",
      description:
        "Why the Person cannot withdraw, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["not_published", "no_longer_open", "not_on_roster"],
              description:
                "not_published: the event is a draft, which only its organizers see, and has no roster to withdraw from until it is published. no_longer_open: the event took place, is settling up, done or cancelled, and takes no more withdrawals. not_on_roster: the Person is not on the event's roster, Interested or Going, so has nothing to withdraw from: they have no participation, or they answered Can't make it."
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
