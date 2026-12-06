defmodule ServerWeb.ConsumerPositionController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  require Logger

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.{ConsumerPositions, Feed, Position}
  alias ServerWeb.Schemas.ConsumerPositionResponse
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.SaveConsumerPositionRequest
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.StreamPosition

  # Before the cast, so a client gets 403 for any consumer but its own,
  # whatever its body.
  plug :require_own_consumer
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

    with {:ok, position} <- StreamPosition.parse(request.position),
         :ok <- refuse_foreign(position) do
      :ok = ConsumerPositions.save(consumer, position)
      json(conn, checkpoint(consumer, {:ok, position}))
    else
      # The spec's pattern lets through what is too large to be a position.
      :error ->
        message = ServerWeb.RenderValidationErrors.position_rule()
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/position", message: message}])

      {:foreign, position} ->
        conn
        |> put_status(:bad_request)
        |> json(%{
          errors: %{
            detail:
              "position #{StreamPosition.event_id(position)} is a position of another " <>
                "database: its transaction ID is one this database has not handed out yet " <>
                "(was the database restored?), so read from the start of the stream"
          }
        })

      {:unchecked, position, error} ->
        detail =
          "the server could not check whether position #{StreamPosition.event_id(position)} " <>
            "is a position of another database, so it saved nothing: try again"

        # The client hears what to do; the log adds why.
        Logger.warning(detail <> " (" <> Exception.message(error) <> ")")

        conn
        |> put_status(:service_unavailable)
        |> json(%{errors: %{detail: detail}})
    end
  end

  # A position the stream would refuse as Last-Event-ID is not saved
  # either: loaded after a restart, it would only get the consumer a 400.
  # A position in transaction 0 is never another database's, since no
  # transaction has ID 0.
  #
  # The check reads the database, which can be away for a moment. The
  # stream serves a position it could not check, since the stream waits
  # for the database anyway and the next reconnect checks again; a save
  # takes the other side: once saved, an unchecked position is what the
  # consumer loads after a restart, so nothing is saved, and the consumer
  # tries again. Any other failure raises, as the save would.
  defp refuse_foreign(%Position{transaction_id: 0}), do: :ok

  defp refuse_foreign(position) do
    if Feed.foreign?(position), do: {:foreign, position}, else: :ok
  rescue
    error ->
      if not Feed.retryable?(error), do: reraise(error, __STACKTRACE__)
      {:unchecked, position, error}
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

  # The consumers are the API clients, each named after its client: the
  # bot's checkpoint is "bot". The path's name is compared as a string, and
  # never made an atom.
  defp require_own_consumer(%{path_params: %{"consumer" => consumer}} = conn, _opts) do
    if consumer == Atom.to_string(conn.assigns.api_client) do
      conn
    else
      conn
      |> put_status(:forbidden)
      |> json(ServerWeb.ErrorJSON.render("403.json", %{}))
      |> halt()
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
