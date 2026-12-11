defmodule ServerWeb.Schemas.EventListEntry do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "EventListEntry",
      description:
        "One event of an event list, as the Person who reads the list may see it: what a client needs to name the event, place it in time and say where the Person stands in it, and to open it (getPersonalEventView, by its event_id). Lighter than the Event, it carries no organizers, roster or counts.",
      type: :object,
      properties: %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event's internal ID (EventId), a UUIDv7."
        },
        title: %Schema{
          type: :string,
          description: "The event's title, also the title of its forum post."
        },
        status: %Schema{
          type: :string,
          enum: [
            "draft",
            "gauging_interest",
            "picking_a_date",
            "scheduled",
            "took_place",
            "settling_up",
            "done",
            "cancelled"
          ],
          description: "Where the event is in its lifecycle, as the Event's status says."
        },
        mode: %Schema{
          type: :string,
          enum: ["fixed_date", "call_for_interest"],
          description: "How the event starts, as the Event's mode says."
        },
        schedule: ServerWeb.Schemas.EventSchedule,
        participation_status: %Schema{
          type: :string,
          nullable: true,
          enum: ["interested", "going", "declined", "withdrawn", nil],
          description:
            "The reading Person's own Participation status in the event, or null while they have no participation in it, or no Person yet. interested: on the roster, not yet committed. going: on the roster, committed, an attendee. declined: answered Can't make it, off the roster. withdrawn: withdrew from the event, off the roster. Removed arrives with the story that adds it."
        }
      },
      required: [:event_id, :title, :status, :mode, :schedule, :participation_status],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
