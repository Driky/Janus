defmodule Mix.Tasks.Api.Gen do
  @moduledoc false

  @doc """
  Runs one client generator's command in the client's folder, with the
  generator's environment variables. Raises if the command exits with a
  non-zero status.
  """
  @spec run_generator!(map()) :: :ok
  def run_generator!(generator) do
    %{name: name, command: command, args: args, cd: cd, env: env} = generator

    case System.cmd(command, args, cd: cd, env: env, into: IO.stream(), stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {_output, status} -> Mix.raise("#{name} generator failed with exit status #{status}")
    end
  end
end
