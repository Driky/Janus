defmodule ServerWeb.ApiSpec do
  @moduledoc """
  The server's OpenAPI document, the single contract between the server and
  its two clients.

  Paths come from the router: every route whose controller declares an
  operation with `OpenApiSpex.ControllerSpecs` is part of the contract, and
  routes without one (such as `/health`) are left out. `mix api.spec` writes
  this document to `api/openapi.json`.
  """

  @behaviour OpenApiSpex.OpenApi

  alias OpenApiSpex.{Info, OpenApi, Paths}

  @title "Janus API"
  @version Mix.Project.config()[:version]

  @impl OpenApi
  def spec do
    %OpenApi{
      info: %Info{title: @title, version: @version},
      paths: Paths.from_router(ServerWeb.Router)
    }
    |> OpenApiSpex.resolve_schema_modules()
  end
end
