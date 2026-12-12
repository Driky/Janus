defmodule ServerWeb.Schemas.DeclineParticipationConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # declineParticipation's 409 only: the ErrorResponse's shape, plus a
  # reason a client tells the conflicts apart by. Every other operation
  # keeps the ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "DeclineParticipationConflict",
      description:
        "Why the Person cannot decline, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["not_published", "no_longer_open", "date_changed", "withdrawn"],
              description:
                "not_published: the event is a draft, which only its organizers see, and takes no decline until it is published. no_longer_open: the event took place, is settling up, done or cancelled, and takes no more RSVP answers. date_changed: the Can't make it clicked was drawn for a date the event no longer has (expected_schedule_event_version is not its schedule_event_version, or is left out once a date set or a reschedule changed the date publishing set): the Person answered for a date they no longer face, and answers again on the event as it is now. withdrawn: the Person withdrew from the event, and comes back by declaring interest, on their own, while the event accepts new attendees, rather than by declining, which would let them skip that rule and lose that they withdrew."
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
