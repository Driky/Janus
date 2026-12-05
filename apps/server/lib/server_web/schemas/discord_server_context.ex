defmodule ServerWeb.Schemas.DiscordServerContext do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordServerId

  OpenApiSpex.schema(
    %{
      title: "DiscordServerContext",
      description:
        "The Discord server a member acts in, and whether Discord grants them admin rights there, as the bot read them from this interaction. Never stored: the next interaction states them again.",
      type: :object,
      properties: %{
        discord_server_id: %Schema{
          type: :string,
          pattern: DiscordServerId.pattern(),
          description:
            "The Discord server's ID (a guild ID, in Discord's API): a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
        },
        administrator: %Schema{
          type: :boolean,
          description:
            "Whether the member holds the Administrator permission in that Discord server, the guild's owner included."
        }
      },
      required: [:discord_server_id, :administrator],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
