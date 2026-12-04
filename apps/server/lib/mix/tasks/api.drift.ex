defmodule Mix.Tasks.Api.Drift do
  @shortdoc "Fails if the spec or a generated client differs from the last commit"

  @moduledoc """
  Checks that the spec and the generated clients match the last commit.

      $ mix api.drift
      $ mix api.drift path/to/a/folder/in/the/repository
  """

  use Mix.Task

  # The spec and the generated clients, from the repository root whichever
  # folder git runs in.
  @generated_paths [":(top)api", ":(top)packages"]

  @impl Mix.Task
  def run([directory]) do
    diff = git!(directory, ["diff", "HEAD", "--" | @generated_paths])

    untracked =
      git!(
        directory,
        ["ls-files", "--others", "--exclude-standard", "--full-name", "--" | @generated_paths]
      )

    case {diff, untracked} do
      {"", ""} ->
        Mix.shell().info("The spec and the generated clients match the last commit.")

      _drift ->
        Mix.shell().info(diff <> untracked)

        Mix.raise(
          "The spec or a generated client differs from the last commit. " <>
            "Run `mix api.gen` in apps/server and commit the result."
        )
    end
  end

  defp git!(directory, args) do
    {output, 0} = System.cmd("git", args, cd: directory)
    output
  end
end
