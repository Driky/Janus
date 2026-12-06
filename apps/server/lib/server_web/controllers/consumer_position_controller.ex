defmodule ServerWeb.ConsumerPositionController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.ConsumerPositions
  alias ServerWeb.ConsumerPositionCheck
  alias ServerWeb.Schemas.ConsumerPositionResponse
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.SaveConsumerPositionRequest
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.StreamPosition

  # Before the cast, so a client gets 403 for any consumer but its own,
  # whatever its body.
  plug ServerWeb.RequireOwnConsumer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  @forbidden {"Nothing is read or saved: the consumer is not the requesting client, which may use its own checkpoint only",
              "application/json", ErrorResponse}

  @consumer_parameter [
    in: :path,
    required: true,
    description: "The consumer, named after the API client that reads the stream, such as bot.",
    schema: %Schema{type: :string}
  ]

  operation :show,
    operation_id: "getConsumerPosition",
    summary: "Read the checkpoint a consumer of the domain event stream saved",
    parameters: [consumer: @consumer_parameter],
    responses: [
      ok: {"The consumer's checkpoint", "application/json", ConsumerPositionResponse},
      forbidden: @forbidden
    ]

  def show(conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params
    json(conn, checkpoint(consumer, ConsumerPositions.fetch(consumer)))
  end

  operation :update,
    operation_id: "saveConsumerPosition",
    summary: "Save a consumer's checkpoint, replacing the one before",
    parameters: [consumer: @consumer_parameter],
    request_body:
      {"The position of the last message the consumer dealt with", "application/json",
       SaveConsumerPositionRequest, required: true},
    responses: [
      ok: {"The checkpoint is saved", "application/json", ConsumerPositionResponse},
      bad_request:
        {"Nothing is saved: the body is not valid JSON, or its position is a position of another database, one whose transaction this database has not reached (the database was restored into a new cluster), which the stream would refuse as Last-Event-ID. The consumer then reads from the start of the stream.",
         "application/json", ErrorResponse},
      forbidden: @forbidden,
      unprocessable_entity:
        {"Nothing is saved: the body is not what is described here, or its position is not one the stream reads as Last-Event-ID",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"Nothing is saved: the database was away for a moment, so the server could not check whether the position is one of another database. The consumer tries again.",
         "application/json", ErrorResponse}
    ]

  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params, and the body in body_params.
  def update(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case ConsumerPositionCheck.check(request.position) do
      {:ok, position} ->
        :ok = ConsumerPositions.save(consumer, position)
        json(conn, checkpoint(consumer, {:ok, position}))

      {:refused, refusal} ->
        ConsumerPositionCheck.refuse(conn, refusal, "saved nothing")
    end
  end

  operation :delete,
    operation_id: "resetConsumerPosition",
    summary: "Clear a consumer's checkpoint, so that it reads the stream from the start",
    description:
      "Clearing a consumer that has no checkpoint is no error: the answer is the same.",
    parameters: [consumer: @consumer_parameter],
    responses: [
      no_content: "The consumer has no checkpoint any more",
      forbidden: @forbidden
    ]

  def delete(conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params
    _cleared = ConsumerPositions.reset(consumer)
    send_resp(conn, :no_content, "")
  end

  # A consumer without a checkpoint gets no position at all, rather than a
  # null one: the generated Elixir client decodes a field of the spec's
  # type or an absent optional one, but not a null (its __fields__/1 drops
  # OpenAPI's nullable).
  defp checkpoint(consumer, {:ok, position}),
    do: %{consumer: consumer, position: StreamPosition.event_id(position)}

  defp checkpoint(consumer, :none), do: %{consumer: consumer}
end
