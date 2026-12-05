defmodule ServerWeb.DiscordPersonController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias ServerWeb.Schemas.DiscordPersonResponse
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ResolveDiscordPersonRequest
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast, so a client other than the bot gets 403 for any
  # Discord server it states, whatever the spec would make of it.
  plug ServerWeb.RequireBotForDiscordServer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :resolve,
    operation_id: "resolveDiscordPerson",
    summary: "Resolve the Person behind a Discord account, creating it on first sight",
    request_body:
      {"The member's Discord account", "application/json", ResolveDiscordPersonRequest,
       required: true},
    responses: [
      created:
        {"The account was seen for the first time: a Person was created for it",
         "application/json", DiscordPersonResponse},
      ok:
        {"A Person was already linked to the account, unchanged", "application/json",
         DiscordPersonResponse},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The body states a Discord server (server), and the client is not the bot: only the bot, which reads Discord interactions, may state where a member acts and their admin rights there",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The body is not the request described here", "application/json",
         ValidationErrorResponse}
    ]

  # CastAndValidate leaves the body, cast by the spec, in body_params. The
  # domain holds rules the spec cannot say, such as a display name that is
  # only whitespace; those come back as a 422 of the same shape. The roles
  # are the Identity context's answer, rendered as they come. A Discord
  # server here came from the bot: ServerWeb.RequireBotForDiscordServer
  # refused it from any other client.
  def resolve(%{body_params: request} = conn, _params) do
    input = %{
      discord_user_id: request.discord_user_id,
      display_name: request.display_name,
      server: server(request)
    }

    case Server.Identity.resolve_discord_person(input) do
      {:ok, %{person: %Person{id: %PersonId{value: person_id}}, created?: created?, roles: roles}} ->
        conn
        |> put_status(if created?, do: :created, else: :ok)
        |> json(%{person_id: person_id, created: created?, roles: roles})

      {:error, {:invalid, field_path, message}} ->
        pointer = "/" <> Enum.join(field_path, "/")
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: pointer, message: message}])
    end
  end

  # Absent when the member acts outside any Discord server.
  defp server(%{server: %{discord_server_id: discord_server_id, administrator: administrator?}}),
    do: %{discord_server_id: discord_server_id, administrator: administrator?}

  defp server(_request), do: nil
end
