defmodule Bot.MoxModeTest do
  # Every test module that uses Mox sets its mode in its first setup, as
  # test_helper.exs explains: a module in global mode leaves Mox global for a
  # moment after its last test, and a module that stubs before setting its
  # own mode can find it so and fail, depending on the order and the load.
  # This test reads the source of every test file and reports a module that
  # uses Mox and whose first setup is not `set_mox_private`,
  # `set_mox_global` or `set_mox_from_context`. A module uses Mox when it
  # imports it, calls it by name, or calls a function of test/support that
  # calls it by name (one level deep: a helper that only calls another
  # helper is not seen).
  use ExUnit.Case, async: true

  @mode_setups [:set_mox_private, :set_mox_global, :set_mox_from_context]

  setup_all do
    %{helpers: mox_helpers()}
  end

  test "every test module that uses Mox sets its mode in its first setup", %{helpers: helpers} do
    test_files = Path.wildcard("test/**/*_test.exs")

    modules_without_mode =
      Enum.flat_map(test_files, &modules_without_mode(File.read!(&1), &1, helpers))

    assert modules_without_mode == []
  end

  # The support helpers stub Mox themselves, so a module whose only use of
  # Mox is a helper's call still needs its mode set first.
  test "reports a module that uses Mox only through a support helper", %{helpers: helpers} do
    path = "helper_only_test.exs"

    source = """
    defmodule HelperOnlyTest do
      use ExUnit.Case, async: false

      setup do
        stub_guild_without_admin_rights()
      end
    end
    """

    assert modules_without_mode(source, path, helpers) == [{path, "HelperOnlyTest"}]
  end

  # The mode is read from the first setup only: one set later can come after
  # a setup that already stubbed.
  test "reports a module that sets its mode after another setup", %{helpers: helpers} do
    path = "late_mode_test.exs"

    source = """
    defmodule LateModeTest do
      use ExUnit.Case, async: false
      import Mox

      setup :verify_on_exit!
      setup :set_mox_private
    end
    """

    assert modules_without_mode(source, path, helpers) == [{path, "LateModeTest"}]
  end

  # The modules of the source that use Mox without setting their mode
  # first, as {path, module name}.
  defp modules_without_mode(source, path, helpers) do
    for {module, body} <- modules(source),
        uses_mox?(body, helpers),
        first_setup(body) not in @mode_setups,
        do: {path, module}
  end

  # Every module the source defines, as {its name, its body's expressions}.
  defp modules(source) do
    {_ast, modules} =
      source
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:defmodule, _, [{:__aliases__, _, _parts} = name, [do: body]]} = node, modules ->
          {node, [{Macro.to_string(name), expressions(body)} | modules]}

        node, modules ->
          {node, modules}
      end)

    Enum.reverse(modules)
  end

  defp expressions({:__block__, _, expressions}), do: expressions
  defp expressions(expression), do: [expression]

  defp uses_mox?(ast, helpers) do
    ast
    |> Macro.prewalker()
    |> Enum.any?(fn
      {:import, _, [{:__aliases__, _, [:Mox]} | _]} -> true
      node -> mox_call?(node) or helper_call?(node, helpers)
    end)
  end

  defp mox_call?({{:., _, [{:__aliases__, _, [:Mox]}, _function]}, _, _arguments}), do: true
  defp mox_call?(_node), do: false

  defp helper_call?({name, _, arguments}, helpers) when is_atom(name) and is_list(arguments),
    do: {name, length(arguments)} in helpers

  defp helper_call?(_node, _helpers), do: false

  # The first `setup` of the module's own body: the callback's name when it
  # names one (alone or first in a list), :block for a setup block or any
  # other form, and :none when the module has no setup.
  defp first_setup(body) do
    Enum.find_value(body, :none, fn
      {:setup, _, [callback]} when is_atom(callback) -> callback
      {:setup, _, [[callback | _]]} when is_atom(callback) -> callback
      {:setup, _, _arguments} -> :block
      _expression -> nil
    end)
  end

  # The public functions of test/support that call Mox by name, as
  # {name, arity}.
  defp mox_helpers do
    for path <- Path.wildcard("test/support/**/*.ex"),
        {:def, _, [head, [do: body]]} <- definitions(File.read!(path)),
        Enum.any?(Macro.prewalker(body), &mox_call?/1),
        do: name_and_arity(head)
  end

  defp definitions(source) do
    source
    |> Code.string_to_quoted!()
    |> Macro.prewalker()
    |> Enum.filter(&match?({:def, _, _}, &1))
  end

  defp name_and_arity({:when, _, [head | _guards]}), do: name_and_arity(head)
  defp name_and_arity({name, _, arguments}) when is_list(arguments), do: {name, length(arguments)}
  defp name_and_arity({name, _, _context}), do: {name, 0}
end
