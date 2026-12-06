defmodule ServerWeb.NewEventDefaultsController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.DiscordUserId
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.NewEventDefaults
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast: only the bot reads Discord interactions, so only it
  # names members by their Discord ID, whatever the spec makes of them.
  plug :require_bot
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :show,
    operation_id: "getNewEventDefaults",
    summary: "Read what the form of a new event is prefilled with for a Discord member",
    description:
      "Only the bot may call it: it names Discord IDs. The bot reads it before it opens the form, which is the first answer to a click and must leave within Discord's 3 seconds, so before the member's Person is resolved: it registers nobody.",
    parameters: [
      discord_user_id: [
        in: :path,
        required: true,
        description:
          "The member's Discord user ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero.",
        schema: %Schema{type: :string, pattern: DiscordUserId.pattern()}
      ],
      discord_server_id: [
        in: :query,
        required: false,
        description:
          "The Discord server the member opens the form in, whose last drafted event gives the zone when their Person remembers none. Absent outside any server, as in a direct message.",
        schema: %Schema{type: :string, pattern: DiscordServerId.pattern()}
      ]
    ],
    responses: [
      ok: {"The form's defaults", "application/json", NewEventDefaults},
      forbidden:
        {"The client is not the bot, which alone may name Discord members", "application/json",
         ErrorResponse},
      unprocessable_entity:
        {"The Discord user ID or the Discord server ID is not a snowflake", "application/json",
         ValidationErrorResponse}
    ]

  # The web layer asks the two contexts in turn: the member's own zone from
  # Identity, else the Discord server's last one from Event Planning.
  # Neither calls the other.
  def show(conn, _params) do
    params = conn.private.open_api_spex.params
    discord_server_id = Map.get(params, :discord_server_id)

    {:ok, time_zone} =
      case Server.Identity.time_zone_for_discord_user(params.discord_user_id) do
        {:ok, nil} -> server_time_zone(discord_server_id)
        {:ok, time_zone} -> {:ok, time_zone}
      end

    json(conn, %{time_zone: time_zone})
  end

  defp server_time_zone(nil = _outside_any_server), do: {:ok, nil}

  defp server_time_zone(discord_server_id),
    do: Server.EventPlanning.latest_time_zone(discord_server_id)

  # ServerWeb.RequireApiToken assigned the client.
  defp require_bot(%{assigns: %{api_client: :bot}} = conn, _opts), do: conn

  defp require_bot(conn, _opts) do
    conn
    |> put_status(:forbidden)
    |> json(ServerWeb.ErrorJSON.render("403.json", %{}))
    |> halt()
  end
end
