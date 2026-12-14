defmodule ServerWeb.Schemas.DatePollNotFound do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # getDatePoll's 404 only: the ErrorResponse's shape, plus a reason that
  # tells an event with no poll from an event the reader may not see, and
  # both from the 404 of a server without the route, which a client must
  # not take for either.
  OpenApiSpex.schema(
    %{
      title: "DatePollNotFound",
      description:
        "Why no date poll is answered: the ErrorResponse's shape, with a machine-readable reason. A 404 without it, such as one from a server older than this operation, says neither.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["event_not_found", "no_poll"],
              description:
                "event_not_found: no event has this ID, or it is a draft the reader may not see. no_poll: the reader may see the event, and no date poll was ever opened on it."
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
