defmodule ServerWeb.Schemas.EventSchedule do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "EventSchedule",
      description:
        "When an event takes place, or null while it has no start yet (a call for interest with no date, or a date poll still open): its start and end as UTC instants, the IANA time zone its organizer stated the start in, and its duration. A client shows the time in the event's zone (as emails do) or in the viewer's own (as the web app and Discord timestamps do) from the instants and the zone. The server keeps the start as the instant its zone's rules gave when the event was drafted: should those rules change before the event, the instant keeps its UTC moment, and the local time it shows moves.",
      type: :object,
      nullable: true,
      properties: %{
        starts_at: %Schema{
          type: :string,
          format: :"date-time",
          description: "The instant the event starts, in UTC (RFC 3339, with Z)."
        },
        ends_at: %Schema{
          type: :string,
          format: :"date-time",
          description:
            "The instant the event ends, in UTC (RFC 3339, with Z): its start plus its duration."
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
        },
        tentative: %Schema{
          type: :boolean,
          description:
            "Whether the date is tentative, the organizers' guess so far, which a client marks as such: a call for interest's date, until an organizer sets the date (setDate), which fixes it for good, or opens a date poll (openDatePoll), which clears it: the date chosen from the poll, by an organizer (pickDate) or by auto-accept at the poll deadline, is fixed for good. A fixed date's is never tentative."
        }
      },
      required: [:starts_at, :ends_at, :time_zone, :duration_minutes, :tentative],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
