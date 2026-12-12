defmodule ServerWeb.EventRosterController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias ServerWeb.EventBody
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.EventRoster
  alias ServerWeb.Schemas.ValidationErrorResponse

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :show,
    operation_id: "getEventRoster",
    summary: "Read the roster of a published event, as a reader acting for no Person",
    description:
      "For a reader acting for no Person, such as the bot's domain event handlers, which render current state with no actor: the bot reads who is Interested now to ask them to confirm once an event's date is set. It names no Person, so it sees published events only, as getEvent does for such a reader; a Person reads the roster with their own status through getPersonalEventView.",
    parameters: [
      event_id: [
        in: :path,
        required: true,
        description: "The event's internal ID (EventId), a UUIDv7.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok: {"The event's roster", "application/json", EventRoster},
      not_found:
        {"No event has this ID, or it is a draft, cancelled or not: a draft is private to its organizers until it is published, so a reader acting for no Person sees none",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The event ID is not a UUID", "application/json", ValidationErrorResponse}
    ]

  # Event Planning gives the roster's participations, then Identity says
  # who the participants are: neither context calls the other.
  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params under atom keys.
  def show(conn, _params) do
    %{event_id: event_id} = conn.private.open_api_spex.params

    case Server.EventPlanning.get_roster(event_id) do
      {:ok, roster} ->
        json(conn, %{roster: EventBody.roster(event_id, roster)})

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> json(ServerWeb.ErrorJSON.render("404.json", %{}))
    end
  end
end
