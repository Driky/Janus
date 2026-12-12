defmodule ServerWeb.Schemas.PersonalEventView do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "PersonalEventView",
      description:
        "What one Person sees of one event in their personal event view: the event, their own Participation status, and the event's roster.",
      type: :object,
      properties: %{
        event: ServerWeb.Schemas.Event,
        participation_status: %Schema{
          type: :string,
          nullable: true,
          enum: ["interested", "going", "declined", "withdrawn", nil],
          description:
            "The Person's own Participation status in the event, or null while they have no participation in it. It always agrees with roster: a status that puts the Person on the roster is given only when roster lists them. interested: on the roster, not yet committed. going: on the roster, committed, an attendee. declined: answered Can't make it, off the roster, which does not list them. withdrawn: withdrew from the event, off the roster, which does not list them; they come back by declaring interest. Removed arrives with the story that adds it."
        },
        roster: %Schema{
          type: :array,
          items: ServerWeb.Schemas.RosterParticipant,
          description:
            "The participants on the event's roster, those Interested and those Going, in the order they joined the roster, a participant who declined or withdrew and came back counting from their return, the Person included when they are on it. A participant whose Person is gone (a merge of two Persons will leave one gone) is left out, so the roster can be shorter than event.participation_counts gives, which counts every participant and is read apart from it."
        }
      },
      required: [:event, :participation_status, :roster],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
