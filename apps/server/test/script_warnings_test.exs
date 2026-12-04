defmodule Server.ScriptWarningsTest do
  # Mix evaluates the config files, and Ecto compiles the migrations, outside
  # `mix compile`, so `--warnings-as-errors` does not cover them: a warning in
  # one is printed and the build still passes. These tests fail on it instead.
  #
  # Not async: the migrations test changes a compiler option of the whole VM.
  use ExUnit.Case, async: false

  for env <- [:dev, :test, :prod] do
    test "config.exs and the #{env}.exs it imports compile without warnings" do
      config_file = "config/config.exs"

      warnings = warnings_from(fn -> Config.Reader.read!(config_file, env: unquote(env)) end)

      assert warnings == []
    end
  end

  # The compiler reports warnings in every branch of the file, so reading it
  # for the test environment, which needs no secrets, also covers the
  # production branch.
  test "runtime.exs compiles without warnings" do
    runtime_file = "config/runtime.exs"

    warnings = warnings_from(fn -> Config.Reader.read!(runtime_file, env: :test) end)

    assert warnings == []
  end

  test "the migrations compile without warnings" do
    migration_files = Path.wildcard("priv/repo/migrations/*.exs")
    # The test alias runs `ecto.migrate` first, which may already have loaded
    # these modules into this VM.
    ignore_module_conflict = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, ignore_module_conflict) end)

    warnings = warnings_from(fn -> Enum.each(migration_files, &Code.compile_file/1) end)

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
