defmodule ServerWeb.Schemas.OpenDatePollRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DatePollValues
  alias ServerWeb.Schemas.WallClock

  OpenApiSpex.schema(
    %{
      title: "OpenDatePollRequest",
      description:
        "The Person opening a date poll on an event, and the poll as they state it: its date options, the one duration and the one time zone they share, its deadline, its bump setting and whether its clear leader is auto-accepted. None of it is changed afterwards: the organizers close the poll and open a new one. It states no Discord server: only the event's organizers open a poll, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person opening the poll (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        options: %Schema{
          type: :array,
          minItems: DatePollValues.min_options(),
          maxItems: DatePollValues.max_options(),
          description:
            "The poll's date options, 2 to 25 candidate starts, all distinct and after the current instant; several may fall on the same day. Fewer than 2 or more than 25 is refused with a 422 naming /options; a start that repeats an earlier one, one before the current instant, a day the calendar does not have or a time the zone's clocks skip, with a 422 naming its /options/{index}/starts_at_local.",
          items: %Schema{
            type: :object,
            description: "One date option, as its organizer states it.",
            properties: %{
              starts_at_local: %Schema{
                type: :string,
                pattern: WallClock.pattern(),
                description:
                  "The start on the wall clock of time_zone, to the minute, with no offset: YYYY-MM-DDTHH:MM, such as 2027-03-14T19:30. The server converts it to a UTC instant with the zone's rules, once, as a draft's start is: a start the zone's clocks read twice takes the earlier instant."
              }
            },
            required: [:starts_at_local],
            additionalProperties: false
          }
        },
        duration_minutes: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 43_200,
          description:
            "How long the event lasts, in minutes, whichever date option is chosen: at least 1, at most 30 days."
        },
        time_zone: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 64,
          description:
            "The IANA time zone the date options and the deadline are stated in, such as Europe/Paris, spelled as the IANA database spells it, letter case included. A name the server's time zone database does not know is refused with a 422 naming /time_zone."
        },
        deadline_at_local: %Schema{
          type: :string,
          pattern: WallClock.pattern(),
          description:
            "The poll deadline, when the poll closes by itself, on the wall clock of time_zone, as a date option's start is stated: YYYY-MM-DDTHH:MM. After the current instant and before the earliest date option, so every date option is still ahead when the poll closes; otherwise refused with a 422 naming /deadline_at_local, as a day the calendar does not have or a time the zone's clocks skip is."
        },
        bump_every_day: %Schema{
          type: :boolean,
          description:
            "The poll's bump setting. false: a bump is posted on each of the last 3 days before the deadline. true: on every day of the poll."
        },
        auto_accept: %Schema{
          type: :boolean,
          description:
            "Whether the poll's clear leader is chosen as the event's date when its deadline passes, with nobody acting. true: the event is scheduled then with the one date option ahead, unless there is none (a tie, or nobody available) or its start has passed, the server having been down past it. false, or left out: no date is chosen, and the organizers pick it."
        }
      },
      required: [
        :acting_person_id,
        :options,
        :duration_minutes,
        :time_zone,
        :deadline_at_local,
        :bump_every_day
      ],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
