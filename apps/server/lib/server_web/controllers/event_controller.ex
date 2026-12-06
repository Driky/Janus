defmodule ServerWeb.EventController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Header
  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DraftEventRequest
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.Event
  alias ServerWeb.Schemas.PublishEventRequest
  alias ServerWeb.Schemas.ValidationErrorResponse

  # Before the cast, so a client other than the bot gets 403 for any
  # Discord server it states, whatever the spec would make of it.
  plug ServerWeb.RequireBotForDiscordServer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @not_implemented_description "The server does not carry this operation out yet: the request was valid and nothing was recorded. A later version of the server answers it instead."

  # A draft is private to its organizers until published: telling it apart
  # from a missing event would reveal that it exists.
  @not_found_description "No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published"

  @event_id_parameter [
    in: :path,
    required: true,
    description: "The event's internal ID (EventId), a UUIDv7.",
    schema: %Schema{type: :string, format: :uuid}
  ]

  operation :draft,
    operation_id: "draftEvent",
    summary: "Draft an event with a fixed date, private to its organizers until it is published",
    description:
      "Only the bot may call it: an event belongs to the Discord server whose forum it is posted in, so the request states that Discord server (server), which only the bot may state.",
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

  # Drafting an event is not built yet.
  def draft(conn, _params), do: not_implemented(conn)

  operation :show,
    operation_id: "getEvent",
    summary: "Read an event as the acting Person may see it, or as a reader acting for no Person",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, or for no Person from its domain event handlers, which render current state with no actor; the web app for the Person of its signed-in session. A reader acting for no Person sees published events only.",
    parameters: [
      event_id: @event_id_parameter,
      acting_person_id: [
        in: :query,
        required: false,
        description:
          "The internal ID of the Person reading the event (PersonId, never a Discord ID): a draft is private to its organizers. Absent for a reader acting for no Person, such as the bot's domain event handlers, who sees published events only.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      ok: {"The event, as the acting Person may see it", "application/json", Event},
      not_found:
        {"No event has this ID, or it is a draft the reader may not see: a draft is private to its organizers until it is published, so a reader acting for no Person sees none",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The event ID or the acting Person ID is not a UUID, or the acting Person does not exist",
         "application/json", ValidationErrorResponse},
      not_implemented: {@not_implemented_description, "application/json", ErrorResponse}
    ]

  # Reading an event is not built yet.
  def show(conn, _params), do: not_implemented(conn)

  operation :publish,
    operation_id: "publishEvent",
    summary: "Publish a draft event, so that the bot posts it in the Discord server's forum",
    description:
      "Both clients may call it: the bot for the Person its interaction resolved, the web app for the Person of its signed-in session. Only the bot may add the Discord server the member acts in (server).",
    parameters: [event_id: @event_id_parameter],
    request_body:
      {"The Person publishing the event", "application/json", PublishEventRequest, required: true},
    responses: [
      ok:
        {"The event is published, as it is once published: an event drafted with a fixed date is scheduled",
         "application/json", Event},
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"The client is not the bot, which alone may state a Discord server (server): nothing is recorded",
         "application/json", ErrorResponse},
      not_found: {@not_found_description, "application/json", ErrorResponse},
      conflict:
        {"The event is not a draft: it is already published, or cancelled. Nothing is recorded",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"The event ID in the path, or the body, is not what is described here, or the acting Person does not exist",
         "application/json", ValidationErrorResponse},
      not_implemented: {@not_implemented_description, "application/json", ErrorResponse}
    ]

  # Publishing an event is not built yet.
  def publish(conn, _params), do: not_implemented(conn)

  # The Event Planning context is not built yet, so every operation, once
  # the request passed every check the web layer makes (the token, the
  # bot-only Discord server, the spec's cast), records nothing and says so
  # with a 501 and the body ServerWeb.ErrorJSON renders. The stories that
  # build drafting and publishing replace it, and remove it from the spec.
  defp not_implemented(conn) do
    conn
    |> put_status(:not_implemented)
    |> json(ServerWeb.ErrorJSON.render("501.json", %{}))
  end
end
