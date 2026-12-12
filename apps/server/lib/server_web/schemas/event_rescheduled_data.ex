defmodule ServerWeb.Schemas.EventRescheduledData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "EventRescheduledData",
      "The payload of an EventRescheduled domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date moved."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the organizer who rescheduled it."
        },
        schedule:
          DomainEvent.schedule_schema(
            "The schedule set: a consumer compares it with the event's current schedule to tell whether a later reschedule moved the date since."
          ),
        previous_schedule:
          DomainEvent.schedule_schema(
            "The schedule the event had before, which this one replaced."
          ),
        going_cleared_person_ids: %Schema{
          type: :array,
          items: %Schema{type: :string, format: :uuid},
          description:
            "The PersonIds of the participants who were Going, in the order they joined the roster, none when nobody was: a confirmation was for the old date, so the reschedule turned each of them back to Interested, and a RosterChanged follows when there is at least one."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
