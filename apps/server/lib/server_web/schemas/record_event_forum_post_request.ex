defmodule ServerWeb.Schemas.RecordEventForumPostRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.DiscordIntegration.Domain.ChannelId

  OpenApiSpex.schema(
    %{
      title: "RecordEventForumPostRequest",
      description: "The forum post the bot created for a published event.",
      type: :object,
      properties: %{
        post_id: %Schema{
          type: :string,
          pattern: ChannelId.pattern(),
          description:
            "The forum post's ID, a thread of the event's forum channel: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
        }
      },
      required: [:post_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
