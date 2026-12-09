defmodule ServerWeb.ForumChannelController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias Server.Identity.Domain.DiscordServerId, as: ActingServerId
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ForumChannelResponse
  alias ServerWeb.Schemas.SetForumChannelRequest
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast, so a client other than the bot gets 403 for any
  # Discord server it states, whatever the spec would make of it.
  plug ServerWeb.RequireBotForDiscordServer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :update,
    operation_id: "setForumChannel",
    summary: "Set the forum channel a Discord server's bot posts events in, replacing any before",
    parameters: [
      discord_server_id: [
        in: :path,
        required: true,
        description:
          "The Discord server's ID: a snowflake, an unsigned 64-bit integer, as its decimal string with no leading zero.",
        schema: %Schema{type: :string, pattern: DiscordServerId.pattern()}
      ]
    ],
    request_body:
      {"The forum channel, already locked by the bot", "application/json", SetForumChannelRequest,
       required: true},
    responses: [
      ok:
        {"The forum channel is set for the Discord server", "application/json",
         ForumChannelResponse},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"Nothing is saved: the client is not the bot, which alone may state a Discord server (server), or the member is not a Discord server admin of the Discord server in the path, as the role check of the Identity context decides it from the Discord server they act in",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The Discord server ID in the path, or the body, is not what is described here",
         "application/json", ValidationErrorResponse}
    ]

  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys (and in params, which
  # Plug types with string keys, so Dialyzer refuses an atom key there),
  # and the body in body_params. The domain refuses what the spec's pattern
  # lets through, an ID with a final newline; that comes back as a 422 of
  # the same shape.
  #
  # The web layer orchestrates the two contexts: the Identity context
  # resolves who acts, and its role check decides whether they are Discord
  # server admin of the Discord server in the path; only then does Discord
  # Integration save the forum.
  def update(%{body_params: request} = conn, _params) do
    %{discord_server_id: discord_server_id} = conn.private.open_api_spex.params

    with {:ok, %{actor: actor}} <- Server.Identity.resolve_discord_person(member(request)),
         {:ok, acting_server_id} <- acting_server_id(discord_server_id),
         true <- Server.Identity.discord_server_admin?(actor, acting_server_id) do
      save(conn, discord_server_id, request.forum_channel_id)
    else
      false ->
        conn
        |> put_status(:forbidden)
        |> json(ServerWeb.ErrorJSON.render("403.json", %{}))

      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])
    end
  end

  defp save(conn, discord_server_id, forum_channel_id) do
    input = %{discord_server_id: discord_server_id, forum_channel_id: forum_channel_id}

    case Server.DiscordIntegration.set_forum_channel(input) do
      {:ok,
       %ServerSettings{
         discord_server_id: %DiscordServerId{value: discord_server_id},
         forum_channel: %ChannelId{value: forum_channel_id}
       }} ->
        json(conn, %{discord_server_id: discord_server_id, forum_channel_id: forum_channel_id})

      {:error, {:invalid, field, message}} ->
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/#{field}", message: message}])
    end
  end

  # The member who picked the forum, as the Identity context resolves them,
  # with the Discord server they act in, which the spec requires here. The
  # body is read by field, not matched: Plug types body_params with string
  # keys, so Dialyzer refuses a pattern with an atom key.
  defp member(request) do
    %{
      discord_user_id: request.discord_user_id,
      display_name: request.display_name,
      server: %{
        discord_server_id: request.server.discord_server_id,
        administrator: request.server.administrator
      }
    }
  end

  # The Discord server in the path, as the role check takes it.
  defp acting_server_id(discord_server_id) do
    case ActingServerId.new(discord_server_id) do
      {:ok, acting_server_id} -> {:ok, acting_server_id}
      {:error, {:invalid, message}} -> {:error, {:invalid, [:discord_server_id], message}}
    end
  end
end
