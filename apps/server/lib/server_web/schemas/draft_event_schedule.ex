defmodule ServerWeb.Schemas.DraftEventSchedule do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DraftEventSchedule",
      description:
        "When a new event takes place, as its organizer states it: the start on the wall clock of an IANA time zone, and how long it lasts; or null for a call for interest, an event drafted with no date yet, to see who would come, which publishing makes gauge interest. The server converts the start to a UTC instant with the zone's rules, once, when it drafts the event, and keeps that instant, the zone and the duration. A start the zone's clocks skip when they go forward (in the gap of a daylight saving change) is refused; one they read twice when they go back takes the earlier instant. The start may not be in the past.",
      type: :object,
      nullable: true,
      properties: %{
        starts_at_local: %Schema{
          type: :string,
          pattern: "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}$",
          description:
            "The start on the wall clock of time_zone, to the minute, with no offset: YYYY-MM-DDTHH:MM, such as 2027-03-14T19:30. A day the calendar does not have, a time the zone's clocks skip, or a start before the current instant is refused with a 422 naming /schedule/starts_at_local."
        },
        time_zone: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 64,
          description:
            "The IANA time zone the start is stated in, such as Europe/Paris, spelled as the IANA database spells it, letter case included. A name the server's time zone database does not know is refused with a 422 naming /schedule/time_zone."
        },
        duration_minutes: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 43_200,
          description: "How long the event lasts, in minutes: at least 1, at most 30 days."
        }
      },
      required: [:starts_at_local, :time_zone, :duration_minutes],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
