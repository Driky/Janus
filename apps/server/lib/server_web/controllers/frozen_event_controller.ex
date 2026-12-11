defmodule ServerWeb.FrozenEventController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.FrozenEvents
  alias ServerWeb.ConsumerPositionCheck
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.FreezeEventRequest
  alias ServerWeb.Schemas.FreezeEventResponse
  alias ServerWeb.Schemas.HoldStreamMessageRequest
  alias ServerWeb.Schemas.HoldStreamMessageResponse
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.StreamPosition

  # Before the cast, so a client gets 403 for any consumer but its own,
  # whatever its body.
  plug ServerWeb.RequireOwnConsumer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @consumer_parameter [
    in: :path,
    required: true,
    description: "The consumer, named after the API client that reads the stream, such as bot.",
    schema: %Schema{type: :string}
  ]

  operation :freeze,
    operation_id: "freezeEvent",
    summary:
      "Freeze an Event after a critical handler of the consumer failed on its stream message",
    description:
      "A critical handler is one with a one-time effect that later handlers depend on, such as a direct message. When one fails on a domain event about an Event, the consumer holds back that Event's stream messages, from this one on, until it is handled. The server, in one transaction, finds or creates the Event's frozen record for the consumer (one an overlapping consumer created is reused), parks the stream message as a held parked stream message of it, and saves the consumer's checkpoint at its position, so the consumer moves past it without saving again. The server then retries the frozen Event's head (its lowest held stream message) with a growing delay, through the same `event: replay` messages as a parked stream message's replay, and resumes the Event once every held stream message is handled.",
    parameters: [consumer: @consumer_parameter],
    request_body:
      {"The stream message a critical handler failed on, its Event and why", "application/json",
       FreezeEventRequest, required: true},
    responses: [
      ok: {"The Event is frozen for the consumer", "application/json", FreezeEventResponse},
      bad_request:
        {"Nothing is frozen: the body is not valid JSON, or its position is a position of another database, one whose transaction this database has not reached (the database was restored into a new cluster), which the stream would refuse as Last-Event-ID.",
         "application/json", ErrorResponse},
      forbidden:
        {"Nothing is frozen: the consumer is not the requesting client, which may freeze its own Events only",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is frozen: the body is not what is described here, or its position is not one the stream reads as Last-Event-ID",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"Nothing is frozen: the database was away for a moment, so the server could not check whether the position is one of another database. The consumer may ask again.",
         "application/json", ErrorResponse}
    ]

  def freeze(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case ConsumerPositionCheck.check(request.position) do
      {:ok, position} ->
        {:ok, frozen} = FrozenEvents.freeze(consumer, position, request.event_id, request.error)

        json(conn, %{
          consumer: consumer,
          event_id: frozen.event_id,
          position: StreamPosition.event_id(position),
          frozen_at: DateTime.to_iso8601(frozen.frozen_at)
        })

      {:refused, refusal} ->
        ConsumerPositionCheck.refuse(conn, refusal, "froze nothing")
    end
  end

  operation :hold,
    operation_id: "holdStreamMessage",
    summary: "Hold back a stream message about an Event frozen for the consumer",
    description:
      "The consumer holds back every stream message about an Event frozen for it, rather than handle it, so that the Event's domain events are handled once, in order, once its head is. It asks here for each such stream message: one about an Event it knows is frozen, or one the stream sent as `event: held` (see `streamDomainEvents`). The server, in one transaction with the Event's frozen record locked, parks it as a held parked stream message of the frozen Event (a position held for it already stays as it is) and saves the consumer's checkpoint at its position, answering held; or, when the Event is not frozen for the consumer any more, changes nothing and answers not_frozen.",
    parameters: [consumer: @consumer_parameter],
    request_body:
      {"The stream message to hold back and its Event", "application/json",
       HoldStreamMessageRequest, required: true},
    responses: [
      ok:
        {"Whether the stream message is held back", "application/json", HoldStreamMessageResponse},
      bad_request:
        {"Nothing is held back: the body is not valid JSON, or its position is a position of another database, one whose transaction this database has not reached (the database was restored into a new cluster), which the stream would refuse as Last-Event-ID.",
         "application/json", ErrorResponse},
      forbidden:
        {"Nothing is held back: the consumer is not the requesting client, which may hold back its own stream messages only",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is held back: the body is not what is described here, or its position is not one the stream reads as Last-Event-ID",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"Nothing is held back: the database was away for a moment, so the server could not check whether the position is one of another database. The consumer may ask again.",
         "application/json", ErrorResponse}
    ]

  def hold(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case ConsumerPositionCheck.check(request.position) do
      {:ok, position} ->
        {:ok, outcome} = FrozenEvents.hold(consumer, position, request.event_id)

        json(conn, %{
          consumer: consumer,
          event_id: request.event_id,
          position: StreamPosition.event_id(position),
          outcome: Atom.to_string(outcome)
        })

      {:refused, refusal} ->
        ConsumerPositionCheck.refuse(conn, refusal, "held back nothing")
    end
  end
end
