defmodule Mix.Tasks.Api.Drift do
  @shortdoc "Fails if the spec or a generated client differs from the last commit"

  @moduledoc """
  Checks that the spec, `api/openapi.json`, and the generated clients,
  `packages/client_ex/lib/generated` and `packages/client_ts/src/openapi.ts`,
  match the last commit of the git repository that holds the current folder,
  or the folder given.

      $ mix api.drift
      $ mix api.drift path/to/a/folder/in/the/repository

  It fails, after printing the diff and the new files, if a file there differs
  from the last commit (whether the change is staged or not) or is new and not
  committed. `git diff` alone would miss both a staged change and a new file,
  such as the module of a new schema. Changes elsewhere in the repository,
  hand-written files in `api/` and `packages/` included, are ignored, so it
  can run on a working tree with other work in progress.

  It only compares. `mix api.check`, an alias in `mix.exs`, first regenerates
  the spec and both clients with `mix api.gen`, then runs this task: that is
  the contract drift check, the one CI runs.
  """

  # Mix tasks live outside every boundary namespace; this one belongs with
  # the API contract, so it is checked as part of ServerWeb.
  use Boundary, classify_to: ServerWeb
  use Mix.Task

  # The spec and the generated clients, from the repository root whichever
  # folder git runs in: what `mix api.gen` writes, and nothing else, so an
  # edit to a hand-written file beside them (a README, a package's mix.exs or
  # package.json) is not reported as drift that `mix api.gen` cannot fix. The
  # Elixir client's folder is the `output.location` in
  # packages/client_ex/config/config.exs, replaced whole by its generator,
  # so a new module there is caught too.
  @generated_paths [
    ":(top)api/openapi.json",
    ":(top)packages/client_ex/lib/generated",
    ":(top)packages/client_ts/src/openapi.ts"
  ]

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

  # Only git's standard output is compared: git can succeed and still write a
  # warning to standard error (core.autocrlf on a file with CRLF line
  # endings), which is not drift. What git writes to standard error is kept
  # apart, in a file of its own, since System.cmd/3 can only merge it into
  # the output: a warning is shown through the Mix shell once git succeeds,
  # and when git fails, for example in a folder outside any repository or in
  # one with no commit yet, its error is the message, with nothing written
  # to the terminal behind the task's back. git runs in the C locale, so its
  # messages are in English like the rest of the message, whatever the
  # language of the machine. git's repository variables, such as the GIT_DIR
  # a git hook sets (absolute in a linked worktree), are cleared, as git
  # clears them when it enters another repository: git then finds the
  # repository that holds `directory`, and its root, rather than take the
  # folder as the root of the one they name.
  defp git!(directory, args) do
    errors_path =
      Path.join(System.tmp_dir!(), "api-drift-git-#{System.unique_integer([:positive])}")

    env = [{"LC_ALL", "C"} | cleared_repository_variables()]
    script = ~s(exec git "$@" 2>"$0")

    {output, status} =
      System.cmd("sh", ["-c", script, errors_path | args], cd: directory, env: env)

    errors = read_and_remove(errors_path)

    case status do
      0 ->
        if errors != "", do: Mix.shell().error(String.trim_trailing(errors))
        output

      _failed ->
        command = Enum.join(["git" | args], " ")
        Mix.raise("`#{command}` failed in #{directory} with exit status #{status}:\n#{errors}")
    end
  end

  defp read_and_remove(path) do
    content = File.read!(path)
    File.rm!(path)
    content
  end

  defp cleared_repository_variables do
    {names, 0} = System.cmd("git", ["rev-parse", "--local-env-vars"])
    names |> String.split() |> Enum.map(&{&1, nil})
  end
end
