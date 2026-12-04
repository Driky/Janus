defmodule Mix.Tasks.Api.Gen.Clients do
  @shortdoc "Regenerates both API clients from api/openapi.json"

  @moduledoc """
  Regenerates both clients from `api/openapi.json`, in order:

    1. The Elixir client in `packages/client_ex`, with `mix generate` there
       (oapi_generator).
    2. The TypeScript client in `packages/client_ts`, with `vp run generate`
       there (openapi-typescript).

        $ mix api.gen.clients

  `mix api.gen`, an alias in `mix.exs`, regenerates the spec first and then
  runs this task; use it rather than this task after changing the API. Both
  generators are deterministic, so running them on an unchanged spec leaves
  the working tree clean. It stops at the first generator that fails.

  The Elixir client needs its dependencies (`mix deps.get` in
  `packages/client_ex`), and the TypeScript client needs Vite+ (`vp`) on the
  PATH and `vp install` run at the repository root.
  """

  # Mix tasks live outside every boundary namespace; this one belongs with
  # the API contract, so it is checked as part of ServerWeb.
  use Boundary, classify_to: ServerWeb
  use Mix.Task

  @typedoc """
  A client generator: the command to run, the folder to run it in and the
  environment variables to set for it.
  """
  @type generator :: %{
          name: String.t(),
          command: String.t(),
          args: [String.t()],
          cd: Path.t(),
          env: [{String.t(), String.t()}]
        }

  @impl Mix.Task
  def run(_args) do
    Enum.each(generators(), &run_generator!/1)
  end

  @doc """
  The client generators, in the order they run.

  The Elixir client runs in the dev environment whatever `MIX_ENV` this task
  runs in, because oapi_generator is a dev-only dependency of the client.
  """
  @spec generators() :: [generator()]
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
  @spec run_generator!(generator()) :: :ok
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
