defmodule ServerWeb.Schemas.EventScheduledData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "EventScheduledData",
      "The payload of an EventScheduled domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date was set."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          nullable: true,
          description:
            "The PersonId of the organizer who set the date, directly or by picking a date option, or null when no Person acted: auto-accept chose the date poll's clear leader at the poll deadline."
        },
        schedule:
          DomainEvent.schedule_schema(
            "The schedule set, fixed for good: a consumer compares it with the event's current schedule to tell whether a later change moved the date since."
          )
      }
    ),
    struct?: false,
    derive?: false
  )
end
