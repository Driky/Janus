defmodule ServerWeb.ConsumerPositionController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.ConsumerPositions
  alias ServerWeb.Schemas.ConsumerPositionResponse
  alias ServerWeb.StreamPosition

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

  def show(conn, %{"consumer" => consumer}) do
    json(conn, checkpoint(consumer, ConsumerPositions.fetch(consumer)))
  end

  # A consumer without a checkpoint gets no position at all, rather than a
  # null one: the generated Elixir client decodes a field of the spec's
  # type or an absent optional one, but not a null (its __fields__/1 drops
  # OpenAPI's nullable).
  defp checkpoint(consumer, {:ok, position}),
    do: %{consumer: consumer, position: StreamPosition.event_id(position)}

  defp checkpoint(consumer, :none), do: %{consumer: consumer}
end
