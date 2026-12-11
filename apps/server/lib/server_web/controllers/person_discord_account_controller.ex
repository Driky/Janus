defmodule ServerWeb.PersonDiscordAccountController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.PersonDiscordAccount

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :show,
    operation_id: "getPersonDiscordAccount",
    summary: "Read the Discord account linked to a Person",
    description:
      "Domain events and every context but Identity and Access name Persons by PersonId alone; a client that mentions a Person in Discord reads their Discord account here. The bot reads it when a Person declared interest, to make them follow the event's post.",
    parameters: [
      person_id: [
        in: :path,
        required: true,
        description: "The Person's internal ID (PersonId, never a Discord ID), a UUIDv7.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok: {"The Person's Discord account", "application/json", PersonDiscordAccount}
    ]

  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys.
  def show(conn, _params) do
    %{person_id: person_id} = conn.private.open_api_spex.params
    {:ok, discord_user_id} = Server.Identity.discord_account_of_person(person_id)
    json(conn, %{discord_user_id: discord_user_id})
  end
end
