defmodule ServerWeb.Schemas.EventForumPost do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.DiscordIntegration.Domain.ChannelId

  OpenApiSpex.schema(
    %{
      title: "EventForumPost",
      description:
        "Where a published event is posted in Discord, its forum post reference, or null for an event never published (a draft, or a draft cancelled before it was published): the forum channel, fixed when the event was published (a later /setup that picks another forum does not move it), and the forum post, null until the bot records the post it created there. The first post recorded stays.",
      type: :object,
      nullable: true,
      properties: %{
        forum_channel_id: %Schema{
          type: :string,
          pattern: ChannelId.pattern(),
          description:
            "The forum channel the event is posted in: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
        },
        post_id: %Schema{
          type: :string,
          nullable: true,
          pattern: ChannelId.pattern(),
          description:
            "The event's forum post, a thread of the forum channel, as a snowflake's decimal string, or null until the bot records the post it created."
        }
      },
      required: [:forum_channel_id, :post_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
