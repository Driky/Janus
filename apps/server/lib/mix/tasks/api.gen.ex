defmodule Mix.Tasks.Api.Gen do
  @moduledoc false

  @doc """
  Runs one client generator's command in the client's folder, with the
  generator's environment variables.
  """
  @spec run_generator!(map()) :: :ok
  def run_generator!(generator) do
    %{command: command, args: args, cd: cd, env: env} = generator
    System.cmd(command, args, cd: cd, env: env, into: IO.stream(), stderr_to_stdout: true)
    :ok
  end
end
