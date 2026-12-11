defmodule ServerWeb.Schemas.SetDateConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # setDate's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by. Every other operation keeps the
  # ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "SetDateConflict",
      description:
        "Why the date of the event could not be set, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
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
                "already_scheduled",
                "already_took_place",
                "already_cancelled"
              ],
              description:
                "not_published: the event is a draft, which gets its date by being drafted with it. already_scheduled: its date is fixed already (a fixed date, or one set since). already_took_place: the event took place, is settling up or done. already_cancelled: the event is cancelled. A date is set only on a published event whose date is not fixed yet: one gauging interest or picking a date."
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
