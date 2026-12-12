defmodule ServerWeb.Schemas.ConfirmAttendanceRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ConfirmAttendanceRequest",
      description:
        "The participant confirming they are Going to an event. It states no Discord server: any participant on the event's roster may confirm, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person confirming attendance (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        expected_schedule_event_version: %Schema{
          type: :integer,
          minimum: 1,
          description:
            "The event's schedule_event_version when the Going the Person clicked was drawn, the number of the date they saw: a click on a button drawn for another date is refused as date_changed, nothing being recorded, checked in the same write that records Going. Left out, a button drawn with no number (by a bot older than the number, or for an event whose date is not numbered), the date is taken as the event has it only while publishing set it: once a date set or a reschedule changed it, the post was drawn again with numbered buttons, so the click is refused as date_changed."
        }
      },
      required: [:acting_person_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
