defmodule ServerWeb.EventsByNameController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.DiscordUserId
  alias ServerWeb.EventBody
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.EventListEntry
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast: only the bot reads Discord interactions, so only it
  # names members by their Discord ID, whatever the spec makes of them.
  plug :require_bot
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :index,
    operation_id: "findEventsByName",
    summary:
      "Find the events of a Discord server whose title contains a name, as a Discord member may see them",
    description:
      "Only the bot may call it: it names Discord IDs. The bot suggests the events it answers as a member types an event's name in /event view, an autocomplete Discord sends on each keystroke and takes an answer to within 3 seconds, before and without the member's Person being resolved: it registers nobody. It answers at most 25 events, as Discord takes at most 25 suggestions, newest drafted first, by the visibility getEvent applies: every published event, whatever its status, and the drafts, cancelled ones included, the member's Person organizes; a Discord user with no Person yet sees published events only.",
    parameters: [
      discord_user_id: [
        in: :path,
        required: true,
        description:
          "The member's Discord user ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero.",
        schema: %Schema{type: :string, pattern: DiscordUserId.pattern()}
      ],
      discord_server_id: [
        in: :path,
        required: true,
        description:
          "The Discord server the member types in, whose events are found: a snowflake, as its decimal string with no leading zero.",
        schema: %Schema{type: :string, pattern: DiscordServerId.pattern()}
      ],
      name: [
        in: :query,
        required: false,
        description:
          "What the event's title must contain, whatever its case, without the whitespace around it. The like wildcards % and _ and the backslash match only themselves. Empty, or left out, every event matches. At most 100 characters, as a title holds, and no NUL character, which no title holds. The server counts the 100 in graphemes, as it counts a title, while JSON Schema counts code points, which are never fewer, so a client that keeps within 100 code points is always accepted.",
        schema: %Schema{type: :string, maxLength: 100, pattern: "^[^\\x00]*$"}
      ]
    ],
    responses: [
      ok:
        {"At most 25 events, newest drafted first, each with the member's own status in it",
         "application/json", %Schema{type: :array, maxItems: 25, items: EventListEntry}},
      forbidden:
        {"The client is not the bot, which alone may name Discord members", "application/json",
         ErrorResponse},
      unprocessable_entity:
        {"The Discord user ID or the Discord server ID is not a snowflake, or the name is longer than 100 characters or holds a NUL character",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer asks the two contexts in turn: who the member is from
  # Identity, none for a Discord user with no Person yet, then the events
  # they may see from Event Planning. Neither calls the other.
  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys.
  def index(conn, _params) do
    params = conn.private.open_api_spex.params

    with :ok <- valid(:discord_user_id, DiscordUserId.new(params.discord_user_id)),
         :ok <- valid(:discord_server_id, DiscordServerId.new(params.discord_server_id)) do
      {:ok, entries} =
        Server.EventPlanning.find_events_by_name(%{
          discord_server_id: params.discord_server_id,
          acting_person_id: person_id(params.discord_user_id),
          name: Map.get(params, :name)
        })

      json(conn, Enum.map(entries, &entry_body/1))
    else
      {:error, {:invalid, field, message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/#{field}", message: message}])
    end
  end

  # The spec's snowflake pattern ends with `$`, which lets one trailing
  # newline through: the domain's rule refuses it.
  defp valid(_field, {:ok, _valid}), do: :ok
  defp valid(field, {:error, {:invalid, message}}), do: {:error, {:invalid, field, message}}

  # ServerWeb.RequireApiToken assigned the client.
  defp require_bot(%{assigns: %{api_client: :bot}} = conn, _opts), do: conn

  defp require_bot(conn, _opts) do
    conn
    |> put_status(:forbidden)
    |> json(ServerWeb.ErrorJSON.render("403.json", %{}))
    |> halt()
  end

  defp person_id(discord_user_id) do
    case Server.Identity.person_id_for_discord_user(discord_user_id) do
      {:ok, person_id} -> person_id
      {:error, :not_found} -> nil
    end
  end

  # The EventListEntry the API spec describes, mapped field by field.
  defp entry_body(%{event: event, participation: participation}) do
    %{
      event_id: event.id.value,
      title: event.title.value,
      status: Atom.to_string(event.status),
      mode: Atom.to_string(event.mode),
      schedule: EventBody.schedule(event.schedule),
      participation_status: participation_status(participation)
    }
  end

  defp participation_status(nil), do: nil
  defp participation_status(participation), do: Atom.to_string(participation.status)
end
