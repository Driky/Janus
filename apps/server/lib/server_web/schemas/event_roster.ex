defmodule ServerWeb.Schemas.EventRoster do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "EventRoster",
      description:
        "The roster of an event, as a reader acting for no Person reads it: the participants who are Interested or Going.",
      type: :object,
      properties: %{
        roster: %Schema{
          type: :array,
          items: ServerWeb.Schemas.RosterParticipant,
          description:
            "The participants on the event's roster, those Interested and those Going, in the order they joined the roster, a participant who declined and came back counting from their return, as the personal event view lists them. A participant whose Person is gone (a merge of two Persons will leave one gone) is left out, so the roster can be shorter than the event's participation_counts gives, which counts every participant and is read apart from it."
        }
      },
      required: [:roster],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
