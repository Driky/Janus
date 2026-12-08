defmodule ServerWeb.Schemas.PublishEventRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DiscordServerContext

  OpenApiSpex.schema(
    %{
      title: "PublishEventRequest",
      description:
        "The Person publishing a draft event. From the bot only, it may still state the Discord server they act in (server), which is accepted and ignored, since only the event's organizers publish it, whatever their role in its Discord server; a later version will refuse it.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person publishing the event (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        server: DiscordServerContext
      },
      required: [:acting_person_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
