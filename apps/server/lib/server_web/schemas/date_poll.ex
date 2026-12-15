defmodule ServerWeb.Schemas.DatePoll do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.{DatePollBallot, DatePollLeader, DatePollOption, DatePollValues}

  OpenApiSpex.schema(
    %{
      title: "DatePoll",
      description:
        "A date poll, as everyone who may see its event reads it: its date options with their tally, what leads it, every ballot, and the reader's own. An event's current poll is the one opened last; a poll closed with no date chosen is replaced by the next one opened. Its options, deadline and settings are never changed.",
      type: :object,
      properties: %{
        id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The poll's ID, the date_poll_id of its domain events: a client tells by it whether another poll replaced the one it drew."
        },
        status: %Schema{
          type: :string,
          enum: ["open", "closed"],
          description:
            "open: votes are taken. closed: once and for good, no vote is taken; why is closed_reason."
        },
        closed_reason: %Schema{
          type: :string,
          nullable: true,
          enum: DatePollValues.closed_reasons() ++ [nil],
          description:
            "Why the poll closed, whichever came first, or null while it is open. deadline: its deadline passed, auto-accept choosing a date then or not (chosen_option_id). organizer: an organizer closed it early, without picking. pick: an organizer picked the date while it was open. set_date: an organizer set the event's date directly while it was open. cancel: the event was cancelled while it was open."
        },
        opened_at: %Schema{
          type: :string,
          format: :"date-time",
          description: "The instant the poll was opened, in UTC (RFC 3339, with Z)."
        },
        deadline_at: %Schema{
          type: :string,
          format: :"date-time",
          description:
            "The poll deadline, the instant the poll closes by itself, in UTC (RFC 3339, with Z): before its earliest date option. A poll closed earlier keeps the deadline it was opened with."
        },
        duration_minutes: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 43_200,
          description: "How long the event lasts, in minutes, whichever date option is chosen."
        },
        time_zone: %Schema{
          type: :string,
          description:
            "The IANA time zone its organizer stated the date options and the deadline in, such as Europe/Paris."
        },
        bump_every_day: %Schema{
          type: :boolean,
          description:
            "The poll's bump setting. false: a bump is posted on each of the last 3 days before the deadline. true: on every day of the poll."
        },
        auto_accept: %Schema{
          type: :boolean,
          description:
            "Whether the poll's clear leader is chosen as the event's date when its deadline passes, with nobody acting. true: the event is scheduled then with the one date option ahead, unless there is none (a tie, or nobody available) or its start has passed, the server having been down past it: the date is the organizers' to pick then, as after a poll with false. Every poll answered says it; one that does not comes from a server older than auto-accept, which chooses no date: read it as false."
        },
        chosen_option_id: %Schema{
          type: :string,
          format: :uuid,
          nullable: true,
          description:
            "The date option chosen as the event's date, one of options, or null while none is: an organizer picked it, or auto-accept did at the deadline. A poll closed by a set date or a cancel has none."
        },
        options: %Schema{
          type: :array,
          items: DatePollOption,
          minItems: DatePollValues.min_options(),
          maxItems: DatePollValues.max_options(),
          description: "The poll's date options, earliest start first, each with its tally."
        },
        leader: DatePollLeader,
        ballots: %Schema{
          type: :array,
          items: DatePollBallot,
          description:
            "Every ballot cast in the poll, counted or not, one per Person who voted, in the order they first voted. Discord shows the tally and the viewer's own answers only; the web grid shows the names."
        },
        own_ballot: %Schema{
          oneOf: [DatePollBallot],
          nullable: true,
          description:
            "The ballot of the Person reading the poll, the one in ballots under their PersonId, or null for a reader acting for no Person and for a Person who has not voted in this poll."
        }
      },
      required: [
        :id,
        :status,
        :closed_reason,
        :opened_at,
        :deadline_at,
        :duration_minutes,
        :time_zone,
        :bump_every_day,
        :chosen_option_id,
        :options,
        :leader,
        :ballots,
        :own_ballot
      ],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
