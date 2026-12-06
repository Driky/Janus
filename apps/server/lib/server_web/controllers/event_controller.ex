defmodule ServerWeb.EventController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Header
  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DraftEventRequest
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.Event
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast, so a client other than the bot gets 403 for any
  # Discord server it states, whatever the spec would make of it.
  plug ServerWeb.RequireBotForDiscordServer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @not_implemented_description "The server does not carry this operation out yet: the request was valid and nothing was recorded. A later version of the server answers it instead."

  operation :draft,
    operation_id: "draftEvent",
    summary: "Draft an event with a fixed date, private to its organizers until it is published",
    request_body:
      {"The event to draft, and the Person drafting it", "application/json", DraftEventRequest,
       required: true},
    responses: [
      created:
        {"The event is drafted, private to its organizers, with its first organizer the acting Person",
         "application/json", Event,
         headers: %{
           "Location" => %Header{
             description: "The drafted event's URL, /api/events/{event_id}.",
             schema: %Schema{type: :string}
           }
         }},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The client is not the bot, which alone may state a Discord server (server): nothing is recorded",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The body is not the request described here, or the domain refuses it: a title that is only whitespace, or an acting Person who does not exist",
         "application/json", ValidationErrorResponse},
      not_implemented: {@not_implemented_description, "application/json", ErrorResponse}
    ]

  # Drafting an event is not built yet: the server records nothing and
  # says so, with the body ServerWeb.ErrorJSON renders for the status.
  def draft(conn, _params), do: not_implemented(conn)

  defp not_implemented(conn) do
    conn
    |> put_status(:not_implemented)
    |> json(ServerWeb.ErrorJSON.render("501.json", %{}))
  end
end
