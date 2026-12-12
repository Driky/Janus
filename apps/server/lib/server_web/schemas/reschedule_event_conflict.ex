defmodule ServerWeb.Schemas.RescheduleEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # rescheduleEvent's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by. Every other operation keeps the
  # ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "RescheduleEventConflict",
      description:
        "Why the event could not be rescheduled, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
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
                "not_scheduled",
                "already_took_place",
                "already_cancelled"
              ],
              description:
                "not_published: the event is a draft, which gets its date by being drafted with it. not_scheduled: the event gauges interest or picks a date: its date is set with setDate, not moved. already_took_place: the event took place, is settling up or done. already_cancelled: the event is cancelled. Only a scheduled event is rescheduled."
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
