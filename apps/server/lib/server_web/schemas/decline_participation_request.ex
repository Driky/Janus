defmodule ServerWeb.Schemas.DeclineParticipationRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DeclineParticipationRequest",
      description:
        "The Person answering Can't make it to an event. It states no Discord server: anyone who may see the event may decline, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person declining (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        expected_schedule_event_version: %Schema{
          type: :integer,
          minimum: 1,
          description:
            "The event's schedule_event_version when the Can't make it the Person clicked was drawn, the number of the date they saw: a click on a button drawn for another date is refused as date_changed, nothing being recorded, checked in the same write that records the decline. Left out, a button drawn with no number (before the server kept it, or for an event not scheduled), the decline is taken whatever the date."
        }
      },
      required: [:acting_person_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
