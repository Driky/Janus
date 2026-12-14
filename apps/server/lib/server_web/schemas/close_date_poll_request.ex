defmodule ServerWeb.Schemas.CloseDatePollRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "CloseDatePollRequest",
      description:
        "The Person closing an event's current date poll early, without picking a date. It states no Discord server: only the event's organizers close its poll, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person closing the poll (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        }
      },
      required: [:acting_person_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
