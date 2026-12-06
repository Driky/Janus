defmodule ServerWeb.StreamCrashController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.StreamCrashes
  alias ServerWeb.ConsumerPositionCheck
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ReportStreamCrashRequest
  alias ServerWeb.Schemas.StreamCrashResponse
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.StreamPosition

  # Before the cast, so a client gets 403 for any consumer but its own,
  # whatever its body.
  plug ServerWeb.RequireOwnConsumer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :create,
    operation_id: "reportStreamCrash",
    summary: "Report a crash of a consumer's stream process on one stream message",
    description:
      "The server counts the consumer's crashes in a row at one position (a crash at another position starts the count over, and a checkpoint saved at or past it clears it). The crash that reaches the server's threshold (3 by default) parks the stream message: the server saves the consumer's checkpoint at its position, so the consumer resumes after it on its restart, and a Janus admin lists, replays or dismisses it.",
    parameters: [
      consumer: [
        in: :path,
        required: true,
        description:
          "The consumer, named after the API client that reads the stream, such as bot.",
        schema: %Schema{type: :string}
      ]
    ],
    request_body:
      {"The position of the stream message the consumer crashed on, and the crash",
       "application/json", ReportStreamCrashRequest, required: true},
    responses: [
      ok: {"The crash is counted", "application/json", StreamCrashResponse},
      bad_request:
        {"Nothing is counted: the body is not valid JSON, or its position is a position of another database, one whose transaction this database has not reached (the database was restored into a new cluster), which the stream would refuse as Last-Event-ID.",
         "application/json", ErrorResponse},
      forbidden:
        {"Nothing is counted: the consumer is not the requesting client, which may report its own crashes only",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is counted: the body is not what is described here, or its position is not one the stream reads as Last-Event-ID",
         "application/json", ValidationErrorResponse},
      service_unavailable:
        {"Nothing is counted: the database was away for a moment, so the server could not check whether the position is one of another database. The consumer may report the crash again.",
         "application/json", ErrorResponse}
    ]

  def create(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    case ConsumerPositionCheck.check(request.position) do
      {:ok, position} ->
        {:ok, report} = StreamCrashes.report(consumer, position, request.error)

        json(conn, %{
          consumer: consumer,
          position: StreamPosition.event_id(position),
          crashes: report.crashes,
          parked: report.parked
        })

      {:refused, refusal} ->
        ConsumerPositionCheck.refuse(conn, refusal, "counted nothing")
    end
  end
end
