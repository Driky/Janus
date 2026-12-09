defmodule ServerWeb.Schemas.EventOrganizer do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId

  OpenApiSpex.schema(
    %{
      title: "EventOrganizer",
      description:
        "A Person who organizes an event, as a client writes them: a Discord mention for one with a Discord account, their display name otherwise.",
      type: :object,
      properties: %{
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The organizer's internal ID (PersonId), never a Discord ID."
        },
        display_name: %Schema{
          type: :string,
          description: "The name the organizer goes by."
        },
        discord_user_id: %Schema{
          type: :string,
          nullable: true,
          pattern: DiscordUserId.pattern(),
          description:
            "The organizer's Discord user ID, a snowflake as its decimal string with no leading zero, or null for a Person with no Discord account (a web-only Person)."
        }
      },
      required: [:person_id, :display_name, :discord_user_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
