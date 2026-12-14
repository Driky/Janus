defmodule ServerWeb.Schemas.OpenDatePollConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # openDatePoll's 409 only: the ErrorResponse's shape, plus a reason a client
  # tells the conflicts apart by.
  OpenApiSpex.schema(
    %{
      title: "OpenDatePollConflict",
      description:
        "Why no date poll could be opened on the event, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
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
                "poll_already_open",
                "already_scheduled",
                "already_took_place",
                "already_cancelled"
              ],
              description:
                "not_published: the event is a draft, which takes no poll until it is published. poll_already_open: the event is picking a date and its current poll is still open; the organizers close it before they open another. already_scheduled: the event's date is fixed already. already_took_place: the event took place, is settling up or done. already_cancelled: the event is cancelled. A poll is opened only on an event gauging interest, or picking a date with its poll closed."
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
