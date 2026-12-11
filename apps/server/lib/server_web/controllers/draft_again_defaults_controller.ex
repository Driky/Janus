defmodule ServerWeb.DraftAgainDefaultsController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordUserId
  alias ServerWeb.Schemas.DraftAgainDefaults
  alias ServerWeb.Schemas.DraftAgainDefaultsConflict
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast: only the bot reads Discord interactions, so only it
  # names members by their Discord ID, whatever the spec makes of them.
  plug :require_bot
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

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
      ok: {"The form's defaults, from the draft", "application/json", DraftAgainDefaults},
      forbidden:
        {"The client is not the bot, which alone may name Discord members", "application/json",
         ErrorResponse},
      not_found:
        {"No Person is linked to the Discord account, no event has this ID, or it is a draft the member's Person does not organize: a draft is private to its organizers, and only they draft again from it, whatever their role in its Discord server",
         "application/json", ErrorResponse},
      conflict:
        {"The event is not a draft: it is already published, or cancelled (reason not_a_draft). Every reader sees a published event, so this is answered whoever organizes it",
         "application/json", DraftAgainDefaultsConflict},
      unprocessable_entity:
        {"The Discord user ID is not a snowflake, or the event ID is not a UUID",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer asks the two contexts in turn: who the member is from
  # Identity, then the draft they organize from Event Planning. Neither
  # calls the other. CastAndValidate leaves the parameters, cast by the
  # spec, in conn.private.open_api_spex.params under atom keys.
  def show(conn, _params) do
    %{discord_user_id: discord_user_id, event_id: event_id} = conn.private.open_api_spex.params

    with {:ok, person_id} <- Server.Identity.person_id_for_discord_user(discord_user_id),
         {:ok, draft} <-
           Server.EventPlanning.get_draft_to_draft_again(%{
             event_id: event_id,
             acting_person_id: person_id
           }) do
      json(conn, defaults_body(draft))
    else
      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(ServerWeb.ErrorJSON.render("404.json", %{}))

      {:error, :not_a_draft} ->
        conn
        |> put_status(:conflict)
        |> json(%{
          errors: %{
            detail: "The event is not a draft: it is already published, or cancelled.",
            reason: "not_a_draft"
          }
        })
    end
  end

  # ServerWeb.RequireApiToken assigned the client.
  defp require_bot(%{assigns: %{api_client: :bot}} = conn, _opts), do: conn

  defp require_bot(conn, _opts) do
    conn
    |> put_status(:forbidden)
    |> json(ServerWeb.ErrorJSON.render("403.json", %{}))
    |> halt()
  end

  # The DraftAgainDefaults the API spec describes, mapped field by field
  # from the draft, its mode included; one with no start yet has no
  # duration or zone either.
  defp defaults_body(draft) do
    Map.merge(
      %{
        title: draft.title.value,
        description: draft.description.value,
        mode: Atom.to_string(draft.mode)
      },
      schedule_defaults(draft.schedule)
    )
  end

  defp schedule_defaults(nil), do: %{duration_minutes: nil, time_zone: nil}

  defp schedule_defaults(schedule),
    do: %{duration_minutes: schedule.duration.minutes, time_zone: schedule.time_zone.name}
end
