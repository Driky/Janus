defmodule ServerWeb.ForumChannelController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.DiscordIntegration.Domain.ServerSettings
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ForumChannelResponse
  alias ServerWeb.Schemas.SetForumChannelRequest
  alias ServerWeb.Schemas.ValidationErrorResponse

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
  def update(%{body_params: request} = conn, _params) do
    %{discord_server_id: discord_server_id} = conn.private.open_api_spex.params
    input = %{discord_server_id: discord_server_id, forum_channel_id: request.forum_channel_id}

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
end
