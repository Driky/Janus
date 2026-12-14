defmodule ServerWeb.Schemas.CloseDatePollConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # closeDatePoll's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by. A poll closed already is no conflict: it is answered as it is.
  OpenApiSpex.schema(
    %{
      title: "CloseDatePollConflict",
      description:
        "Why the event's date poll could not be closed, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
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
                "no_poll"
              ],
              description:
                "not_published: the event is a draft. no_poll: no date poll was ever opened on the event. A poll closed already is no conflict: it answers 200 with the poll as it is, and records nothing."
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
