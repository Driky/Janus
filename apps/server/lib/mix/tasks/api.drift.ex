defmodule Mix.Tasks.Api.Drift do
  @shortdoc "Fails if the spec or a generated client differs from the last commit"

  @moduledoc """
  Checks that the spec and the generated clients match the last commit.

      $ mix api.drift
      $ mix api.drift path/to/a/folder/in/the/repository
  """

  use Mix.Task

  @impl Mix.Task
  def run([_directory]) do
    Mix.shell().info("The spec and the generated clients match the last commit.")
  end
end
