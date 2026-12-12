defmodule ServerWeb.FrozenEventController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.FrozenEvents
  alias ServerWeb.ConsumerPositionCheck
  alias ServerWeb.RenderValidationErrors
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
        {"Nothing is frozen: the body is not what is described here, its position is not one the stream reads as Last-Event-ID, or the stream message at its position is about another Event than its event_id (when the outbox row at the position is gone, the server cannot tell, and takes the consumer's event_id)",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"Nothing is frozen: the database was away for a moment, so the server could not check whether the position is one of another database. The consumer may ask again.",
         "application/json", ErrorResponse}
    ]

  def freeze(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case ConsumerPositionCheck.check(request.position) do
      {:ok, position} ->
        case FrozenEvents.freeze(consumer, position, request.event_id, request.error) do
          {:ok, frozen} ->
            json(conn, %{
              consumer: consumer,
              event_id: frozen.event_id,
              position: StreamPosition.event_id(position),
              frozen_at: DateTime.to_iso8601(frozen.frozen_at)
            })

          {:error, {:other_event, about}} ->
            refuse_other_event(conn, about)
        end

      {:refused, refusal} ->
        ConsumerPositionCheck.refuse(conn, refusal, "froze nothing")
    end
  end

  operation :hold,
    operation_id: "holdStreamMessage",
    summary: "Hold back a stream message about an Event frozen for the consumer, or an early one",
    description:
      "The consumer holds back every stream message about an Event frozen for it, and every early one, rather than handle it, so that the Event's domain events are handled once, in the order the Event changed (their `event_version`), once its head is. It asks here for each such stream message: one about an Event it knows is frozen, or one the stream sent as `event: held` (see `streamDomainEvents`). The server, in one transaction with the Event's frozen record locked, parks it as a held parked stream message of the frozen Event (a position held for it already stays as it is) and saves the consumer's checkpoint at its position, answering held. When the Event is not frozen for the consumer, the server checks itself whether the stream message is early (a domain event of its Event with a lower `event_version` comes later in the stream), never taking the consumer's word for it: if so, it freezes the Event for order the same way and answers held, and the server replays the held stream messages in version order once the consumer reached the lower versions; if not, it changes nothing and answers not_frozen.",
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
        {"Nothing is held back: the body is not what is described here, its position is not one the stream reads as Last-Event-ID, or the stream message at its position is about another Event than its event_id (when the outbox row at the position is gone, the server cannot tell, and takes the consumer's event_id)",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"Nothing is held back: the database was away for a moment, so the server could not check whether the position is one of another database. The consumer may ask again.",
         "application/json", ErrorResponse}
    ]

  def hold(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case ConsumerPositionCheck.check(request.position) do
      {:ok, position} ->
        case FrozenEvents.hold(consumer, position, request.event_id) do
          {:ok, outcome} ->
            json(conn, %{
              consumer: consumer,
              event_id: request.event_id,
              position: StreamPosition.event_id(position),
              outcome: Atom.to_string(outcome)
            })

          {:error, {:other_event, about}} ->
            refuse_other_event(conn, about)
        end

      {:refused, refusal} ->
        ConsumerPositionCheck.refuse(conn, refusal, "held back nothing")
    end
  end

  operation :retry,
    operation_id: "retryFrozenEvent",
    summary: "Ask for the next retry of an Event frozen for the consumer now",
    description:
      "The consumer repaired what the frozen Event's head failed on outside the stream (the bot drew an Event's forum post from its organizer's setup card), so the retry need not wait for its schedule, up to 10 minutes by default (the server's `max_retry_delay`). The server, in one transaction with the Event's frozen record locked, makes its next retry due now when its head is open and no held stream message of it is replaying, so the retry job asks for the head's replay at its next tick, through the same `event: replay` messages as any retry, marked as a retry asked for. That replay is no automatic retry: it does not count toward the retry count, and should it fail, the next retry is due after the delay the unchanged count gives, so asking again and again costs at most one replay each time and never grows the delay. Nor does it bring the Janus admin's alert forward, which comes 10 minutes by default (the server's `alert_after`) after the freeze became a critical failure, whatever the retries do. It answers 204 when that is done and when there is nothing to do: the Event is not frozen for the consumer, or a replay of it is already in flight, whose outcome sets the next retry.",
    parameters: [
      consumer: @consumer_parameter,
      event_id: [
        in: :path,
        required: true,
        description: "The frozen Event's ID (EventId), a UUIDv7.",
        schema: %Schema{type: :string, format: :uuid}
      ]
    ],
    responses: [
      no_content:
        "The next retry is due now, or there is nothing to do: the Event is not frozen for the consumer, or a replay of it is in flight",
      forbidden:
        {"Nothing changes: the consumer is not the requesting client, which may ask for its own retries only",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing changes: the event_id is not a UUID", "application/json",
         ValidationErrorResponse}
    ]

  def retry(conn, _params) do
    %{consumer: consumer, event_id: event_id} = conn.private.open_api_spex.params
    {:ok, _outcome} = FrozenEvents.retry_now(consumer, event_id)
    send_resp(conn, :no_content, "")
  end

  # The outbox row at the position says which Event its stream message is
  # about; the client named another.
  defp refuse_other_event(conn, about) do
    which = if about, do: "Event #{about}", else: "no Event"

    RenderValidationErrors.call(conn, [
      %{
        pointer: "/event_id",
        message: "the stream message at this position is about #{which}, not this one"
      }
    ])
  end
end
