defmodule Mix.Tasks.Api.Gen do
  @shortdoc "Regenerates the OpenAPI spec and both API clients"

  @moduledoc """
  Regenerates the API contract and both clients generated from it, in order:

    1. `api/openapi.json`, with `mix api.spec`, after recompiling the server.
    2. The Elixir client in `packages/client_ex`, with `mix generate` there
       (oapi_generator).
    3. The TypeScript client in `packages/client_ts`, with `vp run generate`
       there (openapi-typescript).

        $ mix api.gen

  Each step is deterministic, so running it on an unchanged server leaves the
  working tree clean. It stops at the first step that fails.

  The server is recompiled with `--force` because Mix detects changed sources
  by modification time, and an edit made in the same second as the previous
  build can be missed, which would write a stale spec.

  The Elixir client needs its dependencies (`mix deps.get` in
  `packages/client_ex`), and the TypeScript client needs Vite+ (`vp`) on the
  PATH and `vp install` run at the repository root.
  """

  use Mix.Task

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("compile", ["--force"])
    Mix.Task.run("api.spec")
    Enum.each(generators(), &run_generator!/1)
  end

  @doc """
  The client generators, in the order `mix api.gen` runs them.

  The Elixir client runs in the dev environment whatever `MIX_ENV` this task
  runs in, because oapi_generator is a dev-only dependency of the client.
  """
  @spec generators() :: [map()]
  def generators do
    repository_root =
      Mix.Project.project_file()
      |> Path.dirname()
      |> Path.join("../..")
      |> Path.expand()

    [
      %{
        name: "Elixir client",
        command: "mix",
        args: ["generate"],
        cd: Path.join(repository_root, "packages/client_ex"),
        env: [{"MIX_ENV", "dev"}]
      },
      %{
        name: "TypeScript client",
        command: "vp",
        args: ["run", "generate"],
        cd: Path.join(repository_root, "packages/client_ts"),
        env: []
      }
    ]
  end

  @doc """
  Runs one client generator's command in the client's folder, with the
  generator's environment variables. Raises if the command is not on the
  PATH or exits with a non-zero status.
  """
  @spec run_generator!(map()) :: :ok
  def run_generator!(generator) do
    %{name: name, command: command, args: args, cd: cd, env: env} = generator

    executable =
      System.find_executable(command) ||
        Mix.raise("#{name} generator needs #{command}, which is not on the PATH")

    Mix.shell().info("Generating the #{name} in #{cd}")
    cmd_options = [cd: cd, env: env, into: IO.stream(), stderr_to_stdout: true]

    case System.cmd(executable, args, cmd_options) do
      {_output, 0} -> :ok
      {_output, status} -> Mix.raise("#{name} generator failed with exit status #{status}")
    end
  end
end
