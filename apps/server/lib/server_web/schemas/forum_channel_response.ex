defmodule ServerWeb.Schemas.ForumChannelResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ForumChannelResponse",
      description: "The forum channel a Discord server's bot posts events in.",
      type: :object,
      properties: %{
        discord_server_id: %Schema{
          type: :string,
          description: "The Discord server's ID, a snowflake as its decimal string."
        },
        forum_channel_id: %Schema{
          type: :string,
          description:
            "The forum channel's Discord channel ID, a snowflake as its decimal string."
        }
      },
      required: [:discord_server_id, :forum_channel_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
