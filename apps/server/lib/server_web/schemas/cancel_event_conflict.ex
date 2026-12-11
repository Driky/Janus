defmodule ServerWeb.Schemas.CancelEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # cancelEvent's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the conflicts apart by. Every other operation keeps
  # the ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "CancelEventConflict",
      description:
        "Why the event could not be cancelled, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["already_took_place", "no_longer_a_draft"],
              description:
                "already_took_place: the event took place, is settling up or done, and Cancelled is reachable only before Took place. no_longer_a_draft: the cancel was given only while the event is a draft (only_while_draft), and it was published since."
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
