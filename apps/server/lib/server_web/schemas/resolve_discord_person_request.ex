defmodule ServerWeb.Schemas.ResolveDiscordPersonRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId
  alias ServerWeb.Schemas.DiscordServerContext

  OpenApiSpex.schema(
    %{
      title: "ResolveDiscordPersonRequest",
      description:
        "The Discord account of a member who interacts with the bot, and the Discord server they act in (server), which is absent when they act outside any server, as in a direct message.",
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
            "The name the member goes by on Discord, used only to register a new Person. The length bounds here count the whole string, whitespace around it included. When it registers a Person, the server then drops that whitespace and requires what is left to be 1 to 100 characters, so a name that is only whitespace is refused with a 422. For an account already linked to a Person, the name is checked against these bounds only."
        },
        server: DiscordServerContext
      },
      required: [:discord_user_id, :display_name],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
