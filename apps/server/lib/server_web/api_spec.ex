defmodule ServerWeb.ApiSpec do
  @moduledoc """
  The server's OpenAPI document, the single contract between the server and
  its two clients.

  Paths come from the router: every route whose controller declares an
  operation with `OpenApiSpex.ControllerSpecs` is part of the contract, and
  routes without one (such as `/health`) are left out. `mix api.spec` writes
  this document to `api/openapi.json`.

  Every operation requires a client's API token, sent as a bearer token
  (`ServerWeb.RequireApiToken` checks it). The document says so once, at its
  top level, and adds the `401` response to every operation itself, so a
  controller cannot leave either out.

  It adds the other answers the router's `/api` pipelines give before any
  controller runs the same way: `406` to every operation, for a request
  whose `Accept` header takes no JSON (`accepts`).
  """

  @behaviour OpenApiSpex.OpenApi

  alias OpenApiSpex.{
    Components,
    Header,
    Info,
    OpenApi,
    Operation,
    PathItem,
    Paths,
    Schema,
    SecurityScheme
  }

  alias ServerWeb.Schemas.ErrorResponse

  @title "Janus API"
  @version Mix.Project.config()[:version]

  @security_scheme "bearerAuth"
  @unauthorized_status 401
  @not_acceptable_status 406

  @impl OpenApi
  def spec do
    %OpenApi{
      info: %Info{title: @title, version: @version},
      paths: ServerWeb.Router |> Paths.from_router() |> Map.new(&with_pipeline_responses/1),
      components: %Components{
        securitySchemes: %{
          @security_scheme => %SecurityScheme{
            type: "http",
            scheme: "bearer",
            description:
              "A client's API token. Each client (the bot, the web app) has its own, so one can be rotated or revoked without the other."
          }
        }
      },
      security: [%{@security_scheme => []}]
    }
    |> OpenApiSpex.resolve_schema_modules()
  end

  defp with_pipeline_responses({path, %PathItem{} = item}) do
    item =
      item
      |> Map.from_struct()
      |> Map.new(fn
        {method, %Operation{} = operation} -> {method, add_pipeline_responses(operation)}
        field -> field
      end)

    {path, struct!(PathItem, item)}
  end

  defp add_pipeline_responses(%Operation{responses: responses} = operation) do
    unauthorized =
      Operation.response("The request has no valid API token", "application/json", ErrorResponse,
        headers: %{
          "WWW-Authenticate" => %Header{
            description: "Always `Bearer`, the scheme the API token is sent with (RFC 6750).",
            schema: %Schema{type: :string}
          }
        }
      )

    not_acceptable =
      Operation.response(
        "The request's Accept header takes no JSON, the one format the API answers in",
        "application/json",
        ErrorResponse
      )

    responses =
      responses
      |> Map.put_new(@unauthorized_status, unauthorized)
      |> Map.put_new(@not_acceptable_status, not_acceptable)

    %{operation | responses: responses}
  end
end
