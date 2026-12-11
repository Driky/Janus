defmodule ServerWeb.Schemas.Participation do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "Participation",
      description:
        "One Person's part in one event: having one, whatever its status, makes the Person a participant of the event.",
      type: :object,
      properties: %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event's internal ID (EventId), a UUIDv7."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The internal ID of the participant (PersonId, never a Discord ID)."
        },
        status: %Schema{
          type: :string,
          enum: ["interested", "going", "declined"],
          description:
            "The Participation status. interested: on the event's roster, not yet committed. going: on the event's roster, committed, an attendee counted in its headcount and its cost splits. declined: answered Can't make it, off the roster; they come back as Interested. Withdrawn and Removed arrive with the stories that add them."
        }
      },
      required: [:event_id, :person_id, :status],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
