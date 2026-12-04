defmodule Mix.Tasks.Api.Spec do
  @shortdoc "Writes the server's OpenAPI spec as JSON"

  @moduledoc """
  Writes the server's OpenAPI spec, `ServerWeb.ApiSpec`, as JSON.

      $ mix api.spec path/to/openapi.json

  The output is deterministic (see `ServerWeb.ApiSpec.Encoder`), so running it
  again on an unchanged server leaves the file untouched.
  """

  use Mix.Task

  alias ServerWeb.ApiSpec
  alias ServerWeb.ApiSpec.Encoder

  @requirements ["app.config"]

  @impl Mix.Task
  def run([output_path]) do
    File.mkdir_p!(Path.dirname(output_path))
    File.write!(output_path, Encoder.encode!(ApiSpec.spec()))
    Mix.shell().info("Wrote #{output_path}")
  end
end
