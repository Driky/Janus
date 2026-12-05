defmodule ServerWeb.DiscordPersonController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias ServerWeb.Schemas.DiscordPersonResponse
  alias ServerWeb.Schemas.ResolveDiscordPersonRequest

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
         DiscordPersonResponse}
    ]

  def resolve(conn, %{"discord_user_id" => discord_user_id, "display_name" => display_name}) do
    {:ok, %{person: person, created?: created?}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: display_name
      })

    conn
    |> put_status(if created?, do: :created, else: :ok)
    |> json(%{person_id: person.id.value, created: created?})
  end
end
