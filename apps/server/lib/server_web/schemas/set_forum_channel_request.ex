defmodule ServerWeb.Schemas.SetForumChannelRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.DiscordIntegration.Domain.ChannelId
  alias ServerWeb.Schemas.ResolveDiscordPersonRequest

  # The member who picked the forum is described as in
  # ResolveDiscordPersonRequest, whose fields this request takes as they
  # are, so the two cannot drift apart. Its server is required here:
  # setup only exists inside a Discord server.
  @member_properties ResolveDiscordPersonRequest.schema().properties

  OpenApiSpex.schema(
    %{
      title: "SetForumChannelRequest",
      description:
        "The forum channel a Discord server admin picked for the bot to post events in, and the member who picked it, as in ResolveDiscordPersonRequest, with the Discord server they act in (server), which is required here.",
      type: :object,
      properties:
        Map.put(@member_properties, :forum_channel_id, %Schema{
          type: :string,
          pattern: ChannelId.pattern(),
          description:
            "The forum channel's Discord channel ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
        }),
      required: [:forum_channel_id, :discord_user_id, :display_name, :server],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
