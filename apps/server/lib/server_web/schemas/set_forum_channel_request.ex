defmodule ServerWeb.Schemas.SetForumChannelRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.DiscordIntegration.Domain.ChannelId

  OpenApiSpex.schema(
    %{
      title: "SetForumChannelRequest",
      description: "The forum channel a server admin picked for the bot to post events in.",
      type: :object,
      properties: %{
        forum_channel_id: %Schema{
          type: :string,
          pattern: ChannelId.pattern(),
          description:
            "The forum channel's Discord channel ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
        }
      },
      required: [:forum_channel_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
