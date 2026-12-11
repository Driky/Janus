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
          description: "The PersonId of the organizer who set the date."
        },
        schedule: %Schema{
          type: :object,
          description:
            "The schedule set, fixed for good: a consumer compares it with the event's current schedule to tell whether a later change moved the date since.",
          properties: %{
            starts_at: %Schema{
              type: :string,
              format: :"date-time",
              description: "The instant the event starts, in UTC (RFC 3339, with Z)."
            },
            time_zone: %Schema{
              type: :string,
              description:
                "The IANA time zone its organizer stated the start in, such as Europe/Paris."
            },
            duration_minutes: %Schema{
              type: :integer,
              minimum: 1,
              maximum: 43_200,
              description: "How long the event lasts, in minutes."
            }
          },
          required: [:duration_minutes, :starts_at, :time_zone],
          additionalProperties: false
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end
