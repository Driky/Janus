defmodule Mix.Tasks.Api.Gen do
  @moduledoc false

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

    cmd_options = [cd: cd, env: env, into: IO.stream(), stderr_to_stdout: true]

    case System.cmd(executable, args, cmd_options) do
      {_output, 0} -> :ok
      {_output, status} -> Mix.raise("#{name} generator failed with exit status #{status}")
    end
  end
end
