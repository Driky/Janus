defmodule ServerWeb.DatePollController do
  @moduledoc """
  The date poll's operations, in the contract before they are built: each
  action answers 501 until the story that builds it replaces it, so both
  clients are generated from the operation's final shape meanwhile. The
  cast runs already, so a request the spec refuses gets its 422.
  """

  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DatePoll
  alias ServerWeb.Schemas.DatePollNotFound
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ValidationErrorResponse

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @event_id_parameter [
    in: :path,
    required: true,
    description: "The event's internal ID (EventId), a UUIDv7.",
    schema: %Schema{type: :string, format: :uuid}
  ]

  # Every operation's 501, until its story builds it and removes this
  # response from its operation.
  @not_built {"The operation is not built yet: the server has its route and checks the request against this description, but does nothing. A client treats it as it does a server older than the operation",
              "application/json", ErrorResponse}

  operation :show,
    operation_id: "getDatePoll",
    summary:
      "Read an event's current date poll as the acting Person may see it, or as a reader acting for no Person",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved (the Dates tab, the Pick date dropdown), or for no Person from its domain event handlers, which draw the status card's tally with no actor; the web app for the Person of its signed-in session. It answers the event's current poll, the one opened last, open or closed, whatever the event's status since: a scheduled or cancelled event still answers the poll it had. Ballots are public to everyone who may see the event.",
    parameters: [
      event_id: @event_id_parameter,
      acting_person_id: [
        in: :query,
        required: false,
        description:
          "The internal ID of the Person reading the poll (PersonId, never a Discord ID), whose ballot own_ballot answers: a draft is private to its organizers. Absent for a reader acting for no Person, such as the bot's domain event handlers, who sees published events only and has no ballot.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok:
        {"The event's current date poll, with the reader's own ballot", "application/json",
         DatePoll},
      not_found:
        {"No event has this ID, or it is a draft the reader may not see (reason event_not_found), or no date poll was ever opened on the event (reason no_poll)",
         "application/json", DatePollNotFound},
      unprocessable_entity:
        {"The event ID or the acting Person ID is not a UUID, or the acting Person does not exist (/acting_person_id)",
         "application/json", ValidationErrorResponse},
      not_implemented: @not_built
    ]

  def show(conn, _params), do: not_built(conn)

  defp not_built(conn) do
    conn
    |> put_status(:not_implemented)
    |> json(%{errors: %{detail: "This operation is not built yet."}})
  end
end
