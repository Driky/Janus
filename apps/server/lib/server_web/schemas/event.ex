defmodule ServerWeb.Schemas.Event do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordServerId

  OpenApiSpex.schema(
    %{
      title: "Event",
      description:
        "An event being planned, the gathering, as the Person who asked for it may see it.",
      type: :object,
      properties: %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event's internal ID (EventId), a UUIDv7."
        },
        discord_server_id: %Schema{
          type: :string,
          pattern: DiscordServerId.pattern(),
          description:
            "The Discord server the event belongs to, whose forum it is posted in: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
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
          description:
            "Where the event is in its lifecycle. draft: private to its organizers until published. gauging_interest: a call for interest, with a tentative date or none. picking_a_date: a date poll is open, or closed and waiting for the organizers to pick the date. scheduled: the start is fixed; an event drafted with a fixed date becomes scheduled when it is published, a call for interest when an organizer sets its date (setDate) or picks it from its date poll (pickDate), or when auto-accept chooses it at the poll deadline. took_place: its end, its start plus its duration, has passed and the server's scheduler marked it (EventTookPlace); remaining expenses are recorded. settling_up: transfers are proposed, sent and confirmed. done: the post is closed and locked. cancelled: an organizer cancelled it, before it took place."
        },
        title: %Schema{
          type: :string,
          description: "The event's title, also the title of its forum post."
        },
        description: %Schema{
          type: :string,
          description: "What the event is about, as the organizer wrote it. May be empty."
        },
        mode: %Schema{
          type: :string,
          enum: ["fixed_date", "call_for_interest"],
          description:
            "How the event starts, chosen when it is drafted. fixed_date: its schedule is its date, and publishing makes it scheduled. call_for_interest: to see who would come before the date is fixed; its schedule, when it has one, is a tentative date (schedule.tentative says which) until the date is fixed for good, which schedules the event: an organizer sets it (setDate) or picks it from a date poll (pickDate), or auto-accept chooses it at the poll deadline, and publishing makes it gauge interest whether it has one or not."
        },
        schedule: ServerWeb.Schemas.EventSchedule,
        schedule_event_version: %Schema{
          type: :integer,
          minimum: 1,
          nullable: true,
          description:
            "The Event version of the domain event that set the moment the event is scheduled for, the one people confirm Going for: the EventPublished of a fixed date, the EventScheduled of a date set (setDate), picked (pickDate) or chosen by auto-accept, or the EventRescheduled of a reschedule that moved its start or its duration (rescheduleEvent); a change of time zone alone keeps it. Null while the event is not scheduled yet (a draft, or a call for interest whose date is tentative or missing), and for an event scheduled before the server kept it. A client tells a domain event that set the date apart from a later one that set the same date again by it: the bot asks to confirm only for the domain event it names, and the Going and Can't make it it draws for a scheduled event send it back (expected_schedule_event_version in confirmAttendance and declineParticipation), so a click on a button drawn for another date is refused as date_changed, nothing being recorded."
        },
        place: %Schema{
          type: :string,
          nullable: true,
          description:
            "Where the event takes place, as its organizers write it, trimmed of the whitespace around it, at most 1024 characters as people see them (graphemes), or null while none is set. Its organizers set it, change it or clear it with setPlace."
        },
        forum_post: ServerWeb.Schemas.EventForumPost,
        organizer_ids: %Schema{
          type: :array,
          minItems: 1,
          items: %Schema{type: :string, format: :uuid},
          description:
            "The internal IDs (PersonId) of the Persons who organize the event, the one who drafted it first."
        },
        organizers: %Schema{
          type: :array,
          minItems: 0,
          items: ServerWeb.Schemas.EventOrganizer,
          description:
            "The Persons who organize the event, in the order of organizer_ids, with what a client writes them with. An organizer whose Person is gone (a merge of two Persons will leave one gone while events still name it) stays in organizer_ids and is left out here, so this list can be shorter than organizer_ids, even empty."
        },
        participation_counts: %Schema{
          type: :object,
          description:
            "How many participants the event has in each Participation status, counted when the event is read. Withdrawn and Removed join with the stories that add them.",
          properties: %{
            interested: %Schema{
              type: :integer,
              minimum: 0,
              description: "How many participants are Interested. A draft has none."
            },
            going: %Schema{
              type: :integer,
              minimum: 0,
              description:
                "How many participants are Going, the attendees: the headcount, while plus-ones do not exist. A draft, and an event not scheduled yet, has none."
            },
            declined: %Schema{
              type: :integer,
              minimum: 0,
              description:
                "How many participants are Declined, having answered Can't make it, off the roster: those who were on it and those who never were. A draft has none."
            }
          },
          required: [:interested, :going, :declined],
          additionalProperties: false
        },
        frozen: %Schema{
          type: :boolean,
          description:
            "Whether the event is frozen after a critical failure: a client (the bot) holds back the event's domain events because one of its critical handlers failed on one of them, until a retry or the Janus admin settles it. Its effects are delayed, never lost, so a client says that the event's updates are paused while a problem is fixed and that nothing anyone does is lost. An event held back only to restore the order of its domain events (frozen for order), which resumes as soon as the client reached the lower versions, is not frozen here."
        }
      },
      required: [
        :event_id,
        :discord_server_id,
        :status,
        :title,
        :description,
        :mode,
        :schedule,
        :schedule_event_version,
        :place,
        :forum_post,
        :organizer_ids,
        :organizers,
        :participation_counts,
        :frozen
      ],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
