defmodule Bot.ScriptWarningsTest do
  # Mix evaluates the config files outside `mix compile`, so
  # `--warnings-as-errors` does not cover them: a warning in one is printed and
  # the build still passes. These tests fail on it instead.
  use ExUnit.Case, async: true

  for env <- [:dev, :test, :prod] do
    test "config.exs compiles without warnings for #{env}" do
      config_file = "config/config.exs"

      warnings = warnings_from(fn -> Config.Reader.read!(config_file, env: unquote(env)) end)

      assert warnings == []
    end
  end

  # The compiler reports warnings in every branch of the file, so reading it
  # for the test environment, which needs no secrets, also covers the branch
  # that connects to Discord.
  test "runtime.exs compiles without warnings" do
    runtime_file = "config/runtime.exs"

    warnings = warnings_from(fn -> Config.Reader.read!(runtime_file, env: :test) end)

    assert warnings == []
  end

  defp warnings_from(fun) do
    {_result, diagnostics} = Code.with_diagnostics(fun)

    for %{severity: :warning, file: file, position: position, message: message} <- diagnostics do
      path = Path.relative_to_cwd(file)
      line = line_of(position)
      "#{path}:#{line}: #{message}"
    end
  end

  defp line_of({line, _column}), do: line
  defp line_of(line), do: line
end
