defmodule ServerWeb.Schemas.DiscordPersonResponse do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DiscordPersonResponse",
      description: "The Person behind a Discord account.",
      type: :object,
      properties: %{
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The Person's internal ID, a UUIDv7, never a Discord ID."
        },
        created: %Schema{
          type: :boolean,
          description:
            "Whether this request registered the Person. The status says the same (201 or 200), for clients that do not see it."
        },
        roles: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description:
            "The roles the Person holds in the Discord server the request says they act in, as the Identity and Access role check decides them. The one role known today is discord_server_admin, the Discord server admin role, held when they hold admin rights there. Empty when they hold none, or act outside any Discord server. Later versions add roles, so a client ignores a value it does not know."
        }
      },
      required: [:person_id, :created, :roles],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
