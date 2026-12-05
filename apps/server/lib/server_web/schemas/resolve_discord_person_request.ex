defmodule ServerWeb.Schemas.ResolveDiscordPersonRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId

  OpenApiSpex.schema(
    %{
      title: "ResolveDiscordPersonRequest",
      description: "The Discord account of a member who interacts with the bot.",
      type: :object,
      properties: %{
        discord_user_id: %Schema{
          type: :string,
          pattern: DiscordUserId.pattern(),
          description:
            "The member's Discord user ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero."
        },
        display_name: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 100,
          description:
            "The name the member goes by on Discord, used only to register a new Person. Whitespace around it is dropped, and what is left must not be empty."
        }
      },
      required: [:discord_user_id, :display_name],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
