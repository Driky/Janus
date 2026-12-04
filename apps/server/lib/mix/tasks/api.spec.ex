defmodule Mix.Tasks.Api.Spec do
  @shortdoc "Writes the server's OpenAPI spec as JSON"

  @moduledoc """
  Writes the server's OpenAPI spec, `ServerWeb.ApiSpec`, as JSON to
  `api/openapi.json` at the repository root, or to the path given.

      $ mix api.spec
      $ mix api.spec path/to/openapi.json

  The output is deterministic (see `ServerWeb.ApiSpec.Encoder`), so running it
  again on an unchanged server leaves the file untouched.
  """

  # Mix tasks live outside the ServerWeb namespace; this one writes the web
  # layer's API spec, so it is checked as part of ServerWeb.
  use Boundary, classify_to: ServerWeb
  use Mix.Task

  alias ServerWeb.ApiSpec
  alias ServerWeb.ApiSpec.Encoder

  @requirements ["app.config"]

  @impl Mix.Task
  def run([]), do: run([default_path()])

  def run([output_path]) do
    File.mkdir_p!(Path.dirname(output_path))
    File.write!(output_path, Encoder.encode!(ApiSpec.spec()))
    Mix.shell().info("Wrote #{output_path}")
  end

  @doc """
  The committed spec: `api/openapi.json` at the repository root, two levels
  above this Mix project.
  """
  @spec default_path() :: Path.t()
  def default_path do
    Mix.Project.project_file()
    |> Path.dirname()
    |> Path.join("../../api/openapi.json")
    |> Path.expand()
  end
end
