defmodule ServerWeb.Schemas.ConfirmAttendanceConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # confirmAttendance's 409 only: the ErrorResponse's shape, plus a reason
  # a client tells the conflicts apart by. Every other operation keeps the
  # ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "ConfirmAttendanceConflict",
      description:
        "Why the Person cannot be Going, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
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
                "not_scheduled",
                "date_changed",
                "not_on_roster"
              ],
              description:
                "not_published: the event is a draft, which only its organizers see, and takes no Going until it is published and scheduled. no_longer_open: the event took place, is settling up, done or cancelled, and takes no more Going. not_scheduled: the event gauges interest or picks a date, and takes Going once its date is fixed for good, when it is scheduled. date_changed: the Going clicked was drawn for a date the event no longer has (expected_schedule_event_version is not its schedule_event_version, or is left out once a date set or a reschedule changed the date publishing set): the Person never saw the date they would confirm, and clicks Going again on the event as it is now. not_on_roster: the Person is not on the event's roster, having no participation in it or being Declined: anyone joins its roster as Interested first, then confirms Going."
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
