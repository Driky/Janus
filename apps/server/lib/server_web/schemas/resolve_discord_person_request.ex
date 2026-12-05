defmodule ServerWeb.Schemas.ResolveDiscordPersonRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ResolveDiscordPersonRequest",
      description: "The Discord account of a member who interacts with the bot.",
      type: :object,
      properties: %{
        discord_user_id: %Schema{
          type: :string,
          description:
            "The member's Discord user ID: a snowflake, an unsigned 64-bit integer, as its decimal string."
        },
        display_name: %Schema{
          type: :string,
          description:
            "The name the member goes by on Discord, used only to register a new Person."
        }
      },
      required: [:discord_user_id, :display_name],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
