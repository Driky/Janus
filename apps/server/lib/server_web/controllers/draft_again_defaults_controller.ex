defmodule ServerWeb.DraftAgainDefaultsController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId
  alias ServerWeb.Schemas.DraftAgainDefaults

  operation :show,
    operation_id: "getDraftAgainDefaults",
    summary:
      "Read what the form of a new event is prefilled with when a Discord member drafts again from a draft",
    description:
      "Only the bot may call it: it names Discord IDs. A draft whose start has passed cannot be published, and its start cannot be changed yet, so its organizer drafts a new event from it. The bot reads this before it opens the form, which is the first answer to a click and must leave within Discord's 3 seconds, so before the member's Person is resolved: it registers nobody.",
    parameters: [
      discord_user_id: [
        in: :path,
        required: true,
        description:
          "The member's Discord user ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero.",
        schema: %Schema{type: :string, pattern: DiscordUserId.pattern()}
      ],
      event_id: [
        in: :path,
        required: true,
        description: "The draft's internal ID (EventId), a UUIDv7.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok: {"The form's defaults, from the draft", "application/json", DraftAgainDefaults}
    ]

  # The web layer asks the two contexts in turn: who the member is from
  # Identity, then the draft they organize from Event Planning. Neither
  # calls the other.
  def show(conn, %{"discord_user_id" => discord_user_id, "event_id" => event_id}) do
    {:ok, person_id} = Server.Identity.person_id_for_discord_user(discord_user_id)

    {:ok, draft} =
      Server.EventPlanning.get_draft_to_draft_again(%{
        event_id: event_id,
        acting_person_id: person_id
      })

    json(conn, %{
      title: draft.title.value,
      description: draft.description.value,
      duration_minutes: draft.schedule.duration.minutes,
      time_zone: draft.schedule.time_zone.name
    })
  end
end
