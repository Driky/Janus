defmodule ServerWeb.OneTimeEffectController do
  use ServerWeb, :controller
  use OpenApiSpex.ControllerSpecs

  alias OpenApiSpex.Schema
  alias Server.DomainEvents.OneTimeEffects
  alias ServerWeb.Schemas.ClaimOneTimeEffectRequest
  alias ServerWeb.Schemas.ClaimOneTimeEffectResponse
  alias ServerWeb.Schemas.CompleteOneTimeEffectRequest
  alias ServerWeb.Schemas.ErrorResponse
  alias ServerWeb.Schemas.ValidationErrorResponse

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

  operation :claim,
    operation_id: "claimOneTimeEffect",
    summary: "Claim a one-time effect of a domain event before doing it",
    description:
      "A one-time effect, such as the bot's confirm request, must be done once per domain event even when two runs handle that domain event at once (two bots of an overlapping deploy, both live on the stream). A run claims it first, with one statement, so two claims at once never both take it.",
    parameters: [consumer: @consumer_parameter],
    request_body:
      {"The effect, the domain event it is of, the run and its lease", "application/json",
       ClaimOneTimeEffectRequest, required: true},
    responses: [
      ok: {"What the run may do", "application/json", ClaimOneTimeEffectResponse},
      forbidden:
        {"Nothing is claimed: the consumer is not the requesting client, which may claim its own effects only",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is claimed: the body is not what is described here", "application/json",
         ValidationErrorResponse}
    ]

  def claim(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    {:ok, claim} =
      OneTimeEffects.claim(
        consumer,
        Map.take(request, [:effect, :event_id, :event_version]),
        request.claimant,
        :timer.seconds(request.lease_seconds)
      )

    json(conn, claim_body(claim))
  end

  defp claim_body({:resumed, first_claimed_at}),
    do: %{claim: "resumed", first_claimed_at: first_claimed_at}

  defp claim_body(claim), do: %{claim: Atom.to_string(claim)}

  operation :complete,
    operation_id: "completeOneTimeEffect",
    summary: "Record a claimed one-time effect of a domain event as done whole",
    description:
      "The run that claimed the effect did all of it: every later claim of it answers completed, so no run does any of it again, however late. A run completes an effect only after it claimed it; when the effect has no claim, or is completed already, nothing changes.",
    parameters: [consumer: @consumer_parameter],
    request_body:
      {"The effect and the domain event it is of", "application/json",
       CompleteOneTimeEffectRequest, required: true},
    responses: [
      no_content: "The effect is done whole, or has no claim to complete",
      forbidden:
        {"Nothing is completed: the consumer is not the requesting client, which may complete its own effects only",
         "application/json", ErrorResponse},
      unprocessable_entity:
        {"Nothing is completed: the body is not what is described here", "application/json",
         ValidationErrorResponse}
    ]

  def complete(%{body_params: request} = conn, _params) do
    %{consumer: consumer} = conn.private.open_api_spex.params

    :ok =
      OneTimeEffects.complete(consumer, Map.take(request, [:effect, :event_id, :event_version]))

    send_resp(conn, :no_content, "")
  end
end
