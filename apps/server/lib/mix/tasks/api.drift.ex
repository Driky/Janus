defmodule Mix.Tasks.Api.Drift do
  @shortdoc "Fails if the spec or a generated client differs from the last commit"

  @moduledoc """
  Checks that the spec in `api/` and the generated clients in `packages/`
  match the last commit of the git repository that holds the current folder,
  or the folder given.

      $ mix api.drift
      $ mix api.drift path/to/a/folder/in/the/repository

  It fails, after printing the diff and the new files, if a file there differs
  from the last commit (whether the change is staged or not) or is new and not
  committed. `git diff` alone would miss both a staged change and a new file,
  such as the module of a new schema. Changes elsewhere in the repository are
  ignored, so it can run on a working tree with other work in progress.

  It only compares. `mix api.check`, an alias in `mix.exs`, first regenerates
  the spec and both clients with `mix api.gen`, then runs this task: that is
  the contract drift check, the one CI runs.
  """

  # Mix tasks live outside every boundary namespace; this one belongs with
  # the API contract, so it is checked as part of ServerWeb.
  use Boundary, classify_to: ServerWeb
  use Mix.Task

  # The spec and the generated clients, from the repository root whichever
  # folder git runs in.
  @generated_paths [":(top)api", ":(top)packages"]

  @impl Mix.Task
  def run([]), do: run([File.cwd!()])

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
        Mix.shell().info(diff <> untracked_report(untracked))

        Mix.raise(
          "The spec or a generated client differs from the last commit. " <>
            "Run `mix api.gen` in apps/server and commit the result."
        )
    end
  end

  defp untracked_report(""), do: ""
  defp untracked_report(untracked), do: "New files that are not committed:\n" <> untracked

  defp git!(directory, args) do
    {output, 0} = System.cmd("git", args, cd: directory)
    output
  end
end
