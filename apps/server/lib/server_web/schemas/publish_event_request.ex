defmodule ServerWeb.Schemas.PublishEventRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DiscordServerContext

  OpenApiSpex.schema(
    %{
      title: "PublishEventRequest",
      description:
        "The Person publishing a draft event, and, from the bot only, the Discord server they act in (server), so that a server admin of the event's Discord server may publish it as organizer.",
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
