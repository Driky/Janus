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
            "Where the event is in its lifecycle. draft: private to its organizers until published. gauging_interest: a call for interest, with no start yet. picking_a_date: a date poll is open. scheduled: the start is fixed; an event drafted with a fixed start becomes scheduled when it is published. took_place: its date has passed and remaining expenses are recorded. settling_up: transfers are proposed, sent and confirmed. done: the post is closed and locked. cancelled: an organizer cancelled it, before it took place."
        },
        title: %Schema{
          type: :string,
          description: "The event's title, also the title of its forum post."
        },
        description: %Schema{
          type: :string,
          description: "What the event is about, as the organizer wrote it. May be empty."
        },
        schedule: ServerWeb.Schemas.EventSchedule,
        place: %Schema{
          type: :string,
          nullable: true,
          description:
            "Where the event takes place, as its organizers write it, or null while none is set. No operation sets it yet."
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
            "How many participants the event has in each Participation status, counted when the event is read. Going and Declined counts join with the stories that add those statuses.",
          properties: %{
            interested: %Schema{
              type: :integer,
              minimum: 0,
              description: "How many participants are Interested. A draft has none."
            }
          },
          required: [:interested],
          additionalProperties: false
        }
      },
      required: [
        :event_id,
        :discord_server_id,
        :status,
        :title,
        :description,
        :schedule,
        :place,
        :forum_post,
        :organizer_ids,
        :organizers,
        :participation_counts
      ],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
