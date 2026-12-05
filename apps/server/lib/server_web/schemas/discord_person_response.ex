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
        }
      },
      required: [:person_id, :created],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
