defmodule ServerWeb.ParkedStreamMessageController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.ParkedStreamMessages
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ReportParkedStreamMessageReplayRequest
  alias ServerWeb.Schemas.ValidationErrorResponse
  alias ServerWeb.StreamPosition

  # Before the cast, so a client gets 403 for any consumer but its own,
  # whatever its body.
  plug ServerWeb.RequireOwnConsumer
  plug OpenApiSpex.Plug.CastAndValidate, render_error: ServerWeb.RenderValidationErrors

  operation :report_replay,
    operation_id: "reportParkedStreamMessageReplay",
    summary: "Report how the replay of a parked stream message went",
    description:
      "A Janus admin asked for the replay of a parked stream message, and the consumer's stream sent it as an `event: replay` message (see `streamDomainEvents`). The consumer reports here how handling it went: handled closes the parked stream message as replayed, failed opens it again, with the error, for the Janus admin to replay again or dismiss.",
    parameters: [
      consumer: [
        in: :path,
        required: true,
        description:
          "The consumer, named after the API client that reads the stream, such as bot.",
        schema: %Schema{type: :string}
      ],
      position: [
        in: :path,
        required: true,
        description:
          "The opaque position token of the parked stream message, as the replay message gave it.",
        schema: %Schema{type: :string, pattern: StreamPosition.pattern()}
      ]
    ],
    request_body:
      {"How the replay went", "application/json", ReportParkedStreamMessageReplayRequest,
       required: true},
    responses: [
      no_content: "The outcome is recorded",
      bad_request: {"The body is not valid JSON", "application/json", ErrorResponse},
      forbidden:
        {"Nothing is recorded: the consumer is not the requesting client, which may report its own replays only",
         "application/json", ErrorResponse},
      not_found:
        {"Nothing is recorded: no parked stream message of the consumer at that position is replaying that replay (none is parked there, or a Janus admin dismissed it meanwhile, or its outcome was reported already)",
         "application/json", ErrorResponse},
      conflict:
        {"Nothing is recorded: the outcome is of an earlier replay than the one a Janus admin asked for since, which is still replaying. The consumer does not report it again",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is recorded: the body is not what is described here, a failed outcome has no error, or the position is not one the stream sends",
         "application/json", ValidationErrorResponse}
    ]

  def report_replay(%{body_params: request} = conn, _params) do
    %{consumer: consumer, position: token} = conn.private.open_api_spex.params

    with {:ok, position} <- read_position(token),
         {:ok, outcome} <- outcome(request),
         :ok <- ParkedStreamMessages.report_replay(consumer, position, request.replay, outcome) do
      send_resp(conn, :no_content, "")
    else
      # The spec's pattern lets through what is too large to be a position.
      :unreadable ->
        message = ServerWeb.RenderValidationErrors.position_rule()
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/position", message: message}])

      :no_error ->
        message = "a failed outcome says why the replay failed"
        ServerWeb.RenderValidationErrors.call(conn, [%{pointer: "/error", message: message}])

      {:error, :stale_replay} ->
        conn
        |> put_status(:conflict)
        |> json(%{
          errors: %{
            detail:
              "replay #{request.replay} of the parked stream message of consumer #{consumer} at " <>
                "position #{token} is not the latest: a Janus admin asked for it again since"
          }
        })

      {:error, :not_replaying} ->
        conn
        |> put_status(:not_found)
        |> json(%{
          errors: %{
            detail:
              "no parked stream message of consumer #{consumer} at position #{token} is " <>
                "replaying"
          }
        })
    end
  end

  defp read_position(token) do
    case StreamPosition.parse(token) do
      {:ok, position} -> {:ok, position}
      :error -> :unreadable
    end
  end

  defp outcome(%{outcome: "handled"}), do: {:ok, :handled}
  defp outcome(%{outcome: "failed", error: error}), do: {:ok, {:failed, error}}
  defp outcome(%{outcome: "failed"}), do: :no_error
end
