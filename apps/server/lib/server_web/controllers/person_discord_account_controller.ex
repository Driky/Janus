defmodule ServerWeb.PersonDiscordAccountController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.PersonDiscordAccount
  alias ServerWeb.Schemas.PersonDiscordAccountNotFound
  alias ServerWeb.Schemas.ValidationErrorResponse

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :show,
    operation_id: "getPersonDiscordAccount",
    summary: "Read the Discord account linked to a Person",
    description:
      "Domain events and every context but Identity and Access name Persons by PersonId alone; a client that mentions a Person in Discord, or names one it cannot mention, reads their Discord account and display name here. The bot reads it when a Person declared interest, to make them follow the event's post, and when a participant withdrew, to name them to the organizers.",
    parameters: [
      person_id: [
        in: :path,
        required: true,
        description: "The Person's internal ID (PersonId, never a Discord ID), a UUIDv7.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok: {"The Person's Discord account", "application/json", PersonDiscordAccount},
      not_found:
        {"No Person has this PersonId: a merge of two Persons will leave one gone, while the domain events recorded before it keep its PersonId. The reason person_not_found tells it apart from the 404 of a server without this operation",
         "application/json", PersonDiscordAccountNotFound},
      unprocessable_entity:
        {"The PersonId is not a UUID", "application/json", ValidationErrorResponse}
    ]

  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys.
  def show(conn, _params) do
    %{person_id: person_id} = conn.private.open_api_spex.params

    case Server.Identity.discord_account_of_person(person_id) do
      {:ok, account} ->
        json(conn, %{discord_user_id: account.discord_user_id, display_name: account.display_name})

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(%{errors: %{detail: "Not Found", reason: "person_not_found"}})
    end
  end
end
