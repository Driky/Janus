defmodule ServerWeb.EventListController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.EventPlanning.Domain.EventId
  alias Server.Identity.Domain.DiscordServerId
  alias ServerWeb.EventBody
  alias ServerWeb.Schemas.EventListPage
  alias ServerWeb.Schemas.ValidationErrorResponse

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :index,
    operation_id: "listEvents",
    summary:
      "List the events of a Discord server as the acting Person may see them, a page at a time",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (/events), the web app for the Person of its signed-in session. It answers at most 25 events, newest drafted first, by the visibility getEvent applies: every published event, whatever its status, and the drafts, cancelled ones included, the acting Person organizes; each with the Person's own status in it. Without older_than or newer_than it answers the first page.",
    parameters: [
      discord_server_id: [
        in: :path,
        required: true,
        description:
          "The Discord server whose events are listed: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero.",
        schema: %Schema{type: :string, pattern: DiscordServerId.pattern()}
      ],
      acting_person_id: [
        in: :query,
        required: true,
        description:
          "The internal ID of the Person who reads the list (PersonId, never a Discord ID).",
        schema: %Schema{type: :string, format: :uuid}
      ],
      older_than: [
        in: :query,
        required: false,
        description:
          "An EventId, the last of the page the client shows: the page answered is the 25 events drafted right before it, still newest first. Not with newer_than.",
        schema: %Schema{type: :string, format: :uuid}
      ],
      newer_than: [
        in: :query,
        required: false,
        description:
          "An EventId, the first of the page the client shows: the page answered is the 25 events drafted right after it, still newest first. Not with older_than.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok:
        {"A page of the events, newest drafted first, each with the acting Person's own status in it, and whether events lie beyond it",
         "application/json", EventListPage},
      unprocessable_entity:
        {"The Discord server ID is not a snowflake, the acting Person ID is not a UUID, a cursor is not an EventId (a UUIDv7 in lowercase), the acting Person ID is missing, the acting Person does not exist, or both older_than and newer_than are given",
         "application/json", ValidationErrorResponse}
    ]

  # The web layer checks with Identity that the acting Person exists, then
  # asks Event Planning for the page: neither context calls the other.
  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys.
  def index(conn, _params) do
    params = conn.private.open_api_spex.params

    with :ok <- valid(:discord_server_id, DiscordServerId.new(params.discord_server_id)),
         {:ok, page} <- page(params),
         :ok <- acting_person_exists(params.acting_person_id) do
      {:ok, page} =
        Server.EventPlanning.list_events(%{
          discord_server_id: params.discord_server_id,
          acting_person_id: params.acting_person_id,
          page: page
        })

      json(conn, %{
        events: Enum.map(page.entries, &EventBody.event_list_entry/1),
        has_older: page.has_older,
        has_newer: page.has_newer
      })
    else
      {:error, {:invalid, field, message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/#{field}", message: message}])
    end
  end

  # The spec's snowflake pattern ends with `$`, which lets one trailing
  # newline through: the domain's rule refuses it.
  defp valid(_field, {:ok, _valid}), do: :ok
  defp valid(field, {:error, {:invalid, message}}), do: {:error, {:invalid, field, message}}

  defp acting_person_exists(acting_person_id) do
    if Server.Identity.person_exists?(acting_person_id),
      do: :ok,
      else: {:error, {:invalid, :acting_person_id, "no Person has this ID"}}
  end

  # A page lies on one side of one event, so a request that names both
  # sides says nothing a page could answer.
  defp page(%{older_than: _older_than, newer_than: _newer_than}),
    do: {:error, {:invalid, :newer_than, "cannot be given with older_than"}}

  defp page(%{older_than: event_id}), do: cursor(:older_than, event_id)
  defp page(%{newer_than: event_id}), do: cursor(:newer_than, event_id)
  defp page(_params), do: {:ok, :first}

  # The spec checks only that a cursor is a UUID: the domain's rule
  # refuses one that is no EventId, such as a UUIDv4 or an uppercase one.
  defp cursor(side, event_id) do
    with :ok <- valid(side, EventId.new(event_id)), do: {:ok, {side, event_id}}
  end
end
