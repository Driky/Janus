defmodule ServerWeb.Schemas.PersonDiscordAccount do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId

  OpenApiSpex.schema(
    %{
      title: "PersonDiscordAccount",
      description:
        "The Discord account linked to a Person, which a client needs to mention them in Discord: the bot makes a Person who declared interest follow the event's post by mentioning them.",
      type: :object,
      properties: %{
        discord_user_id: %Schema{
          type: :string,
          nullable: true,
          pattern: DiscordUserId.pattern(),
          description:
            "The Person's Discord user ID, a snowflake as its decimal string with no leading zero, or null for a Person with no Discord account (a web-only Person)."
        }
      },
      required: [:discord_user_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
