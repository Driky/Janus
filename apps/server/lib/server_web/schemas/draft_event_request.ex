defmodule ServerWeb.Schemas.DraftEventRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DiscordServerContext
  alias ServerWeb.Schemas.DraftEventSchedule

  OpenApiSpex.schema(
    %{
      title: "DraftEventRequest",
      description:
        "A new event drafted by a member in a Discord server, private to its organizers until it is published, in the mode the member chose: a fixed date, whose schedule is its start and duration, or a call for interest, with a tentative date or none.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person drafting the event (PersonId, never a Discord ID), who becomes its first organizer. The bot sends the Person its interaction resolved with resolveDiscordPerson."
        },
        server: DiscordServerContext,
        title: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 100,
          description:
            "The event's title, which becomes the title of its forum post, so at most 100 characters, Discord's limit on a thread's name. The length bounds here count characters as people see them (graphemes), as the server counts them, over the whole string, whitespace around it included, while Discord counts its own way, so a title within these bounds can still be longer than Discord takes. The server may refuse with a 422 a title that is only whitespace."
        },
        description: %Schema{
          type: :string,
          minLength: 0,
          maxLength: 4000,
          description:
            "What the event is about, as the organizer wrote it, at most 4000 characters, Discord's limit on a form's paragraph field. The length bounds here count characters as people see them (graphemes), as the server counts them, while Discord counts its own way. May be empty."
        },
        mode: %Schema{
          type: :string,
          enum: ["fixed_date", "call_for_interest"],
          description:
            "How the event starts. fixed_date: its schedule is its date, which publishing makes scheduled. call_for_interest: to see who would come before the date is fixed, which publishing makes gauge interest; its schedule, when it has one, is a tentative date, until an organizer sets or picks the date, or auto-accept chooses it at the deadline of a date poll. Optional, for the clients older than the mode: a request without it is in the mode its schedule states, fixed_date with a schedule and call_for_interest with a null one, and is the same request as one stating that mode, for the idempotency key too. The bot always sends it. A later version may make it required, once every client sends it."
        },
        schedule: %Schema{
          oneOf: [DraftEventSchedule],
          nullable: true,
          description:
            "When the event takes place: its date for a fixed date, which needs one (null is refused with a 422 naming /schedule); a tentative date for a call for interest, or null for one with no date yet. A tentative start follows the same rules as a fixed one."
        },
        drafted_again_from: %Schema{
          type: :string,
          format: :uuid,
          nullable: true,
          description:
            "The internal ID (EventId) of the draft this one is drafted again from, with Draft again, absent or null for a new event. The new draft gets the place that draft holds when this request is drafted, since the form the organizer types in cannot carry it, and no PlaceSet is recorded for it. Only an event the acting Person organizes may be named: any ID that is not one, a UUID that is not an EventId (version 7) included, is refused with one 422 naming /drafted_again_from, so the answer reveals nothing of an event they may not see, checked after every other field. Its status is not checked: a draft published or cancelled since the form opened still holds what its organizer typed. The bot sends it for a form opened by Draft again."
        },
        idempotency_key: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 100,
          description:
            "An opaque key the client makes unique for each draft it means to make, so a request it retries drafts once. Keys are kept per acting Person: the same key again with the same request records nothing and answers 201 with the event the first request drafted, as it is now, and its Location (a draft drafted again keeps the place copied when it was drafted, whatever its source holds since); the same key with a request that differs in its Discord server, title, description, mode, schedule or drafted_again_from is refused with a 422 naming /idempotency_key, a null schedule comparing equal only to another null schedule. The bot sends discord-interaction: followed by the ID of the form submission's interaction."
        }
      },
      required: [
        :acting_person_id,
        :server,
        :title,
        :description,
        :schedule,
        :idempotency_key
      ],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
