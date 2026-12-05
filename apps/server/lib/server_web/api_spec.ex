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

  alias ServerWeb.Schemas.{DomainEvent, ErrorResponse}

  @title "Janus API"
  @version Mix.Project.config()[:version]

  @security_scheme "bearerAuth"
  @unauthorized_status 401

  @impl OpenApi
  def spec do
    %OpenApi{
      info: %Info{title: @title, version: @version},
      paths: ServerWeb.Router |> Paths.from_router() |> Map.new(&with_unauthorized_response/1),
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
    # No operation references the domain event envelope (the event stream
    # will), so it is added on its own for the clients to be generated from.
    |> OpenApiSpex.add_schemas([DomainEvent])
  end

  defp with_unauthorized_response({path, %PathItem{} = item}) do
    item =
      item
      |> Map.from_struct()
      |> Map.new(fn
        {method, %Operation{} = operation} -> {method, add_unauthorized_response(operation)}
        field -> field
      end)

    {path, struct!(PathItem, item)}
  end

  defp add_unauthorized_response(%Operation{responses: responses} = operation) do
    unauthorized =
      Operation.response("The request has no valid API token", "application/json", ErrorResponse,
        headers: %{
          "WWW-Authenticate" => %Header{
            description: "Always `Bearer`, the scheme the API token is sent with (RFC 6750).",
            schema: %Schema{type: :string}
          }
        }
      )

    %{operation | responses: Map.put_new(responses, @unauthorized_status, unauthorized)}
  end
end
