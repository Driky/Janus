defmodule ServerWeb.Schemas.PersonDiscordAccount do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId

  OpenApiSpex.schema(
    %{
      title: "PersonDiscordAccount",
      description:
        "The Discord account linked to a Person, which a client needs to mention them in Discord, and the name they go by, which names one it cannot mention: the bot makes a Person who declared interest follow the event's post by mentioning them, and names a participant who withdrew to the organizers.",
      type: :object,
      properties: %{
        discord_user_id: %Schema{
          type: :string,
          nullable: true,
          pattern: DiscordUserId.pattern(),
          description:
            "The Person's Discord user ID, a snowflake as its decimal string with no leading zero, or null for a Person with no Discord account (a web-only Person)."
        },
        display_name: %Schema{
          type: :string,
          description:
            "The name the Person goes by: their Discord global display name, or username, when they were registered, for a Discord member."
        }
      },
      required: [:discord_user_id, :display_name],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
