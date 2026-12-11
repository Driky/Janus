defmodule ServerWeb.Schemas.RosterParticipant do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId

  OpenApiSpex.schema(
    %{
      title: "RosterParticipant",
      description:
        "A participant on an event's roster, with their Participation status, as a client writes them: a Discord mention for one with a Discord account, their display name otherwise.",
      type: :object,
      properties: %{
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The participant's internal ID (PersonId), never a Discord ID."
        },
        display_name: %Schema{
          type: :string,
          description: "The name the participant goes by."
        },
        discord_user_id: %Schema{
          type: :string,
          nullable: true,
          pattern: DiscordUserId.pattern(),
          description:
            "The participant's Discord user ID, a snowflake as its decimal string with no leading zero, or null for a Person with no Discord account (a web-only Person)."
        },
        status: %Schema{
          type: :string,
          enum: ["interested", "going"],
          description:
            "The participant's Participation status, one of those on the roster. interested: on the roster, not yet committed. going: on the roster, committed, an attendee counted in the event's headcount and its cost splits."
        }
      },
      required: [:person_id, :display_name, :discord_user_id, :status],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
