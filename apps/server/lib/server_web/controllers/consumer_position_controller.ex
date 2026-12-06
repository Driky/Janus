defmodule ServerWeb.ConsumerPositionController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.ConsumerPositions
  alias ServerWeb.Schemas.ConsumerPositionResponse
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.SaveConsumerPositionRequest
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.StreamPosition

  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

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
      ok: {"The consumer's checkpoint", "application/json", ConsumerPositionResponse}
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
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is saved: the body is not what is described here, or its position is not one the stream reads as Last-Event-ID",
         "application/json", ValidationErrorResponse}
    ]

  # CastAndValidate leaves the parameters, cast by the spec, in
  # conn.private.open_api_spex.params, and the body in body_params.
  def update(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case StreamPosition.parse(request.position) do
      {:ok, position} ->
        :ok = ConsumerPositions.save(consumer, position)
        json(conn, checkpoint(consumer, {:ok, position}))

      # The spec's pattern lets through what is too large to be a position.
      :error ->
        message = ServerWeb.RenderValidationErrors.position_rule()
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/position", message: message}])
    end
  end

  # A consumer without a checkpoint gets no position at all, rather than a
  # null one: the generated Elixir client decodes a field of the spec's
  # type or an absent optional one, but not a null (its __fields__/1 drops
  # OpenAPI's nullable).
  defp checkpoint(consumer, {:ok, position}),
    do: %{consumer: consumer, position: StreamPosition.event_id(position)}

  defp checkpoint(consumer, :none), do: %{consumer: consumer}
end
