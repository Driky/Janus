defmodule Bot.Discord.Infrastructure.InteractionCallersTest do
  # Every interaction is acknowledged, then resolves the acting Person, then
  # reaches its handler's work, because only the interaction handling takes
  # those steps. The tables' checks and the table walk test cannot see a
  # module that takes one itself, so this test reads who calls them in the
  # bot's compiled code: every remote call, function capture and `apply/3`
  # of a literal function name in the abstract code of the :bot
  # application's modules. In the test environment those are the modules
  # of lib, dev and test/support, so a test helper that took a step itself
  # fails it too; the test files are not among them.
  #
  # A call through a module held in a variable, as `discord_api()` returns
  # the Discord API's, has no module to read. The tests of `resolve/1`, of
  # the port's `resolve_person` and of `create_interaction_response` match
  # such a call by its function's name (and, for `resolve/1`, its arity)
  # alone. The others match only calls that name the module, as does the
  # check of Nostrum's own `create_response`: `run` is too common a name to
  # match alone, and the interaction handling calls the handlers'
  # callbacks through a variable itself, so a callback called that way is
  # not seen.
  use ExUnit.Case, async: true

  alias Bot.Discord.Application.ResolveActingPerson
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.ModalRouter
  alias Bot.Discord.Infrastructure.NostrumApi
  alias Bot.Discord.Infrastructure.SelectRouter

  setup_all do
    %{calls: bot_calls()}
  end

  # A call to `resolve/1` through a module held in a variable may be one to
  # ActingPerson, and no other module defines `resolve/1`.
  test "only the interaction handling resolves the acting Person", %{calls: calls} do
    expected_callers = [InteractionHandling]

    assert callers(calls, &acting_person_resolution?/1) == expected_callers
  end

  # Below ActingPerson, the Person is resolved by the use case it runs,
  # which calls the server port, so a module that skips ActingPerson for
  # either is caught too.
  test "only ActingPerson runs the use case that resolves the acting Person", %{calls: calls} do
    expected_callers = [ActingPerson]

    assert callers(calls, &resolution_use_case?/1) == expected_callers
  end

  # The port's callback is matched in any module, a variable's included,
  # since the use case reaches the port through the module it is given.
  # The port's implementation, ServerClient, calls its own resolve_person
  # functions only locally, which is no call to another module, and the
  # tests' mock of the port is not part of the bot.
  test "only the use case that resolves the acting Person calls the server port's resolve_person",
       %{calls: calls} do
    expected_callers = [ResolveActingPerson]

    assert callers(calls, &match?({_module, :resolve_person, _arity}, &1)) == expected_callers
  end

  # The interaction handling sends every handler's acknowledgement, and the
  # routing the button, form and dropdown routers share answers a click,
  # a submission or a pick it cannot route that the button, form or
  # dropdown no longer works.
  # Nostrum's own call is made by the adapter the Discord API is wired to
  # in production, and by nothing else.
  test "only the interaction handling and the custom ID routing send an interaction response",
       %{calls: calls} do
    expected_callers = [CustomIdRouting, InteractionHandling, NostrumApi]

    assert callers(calls, &interaction_response?/1) == expected_callers
  end

  # The interaction handling calls them through the handler module it is
  # given, which leaves no module to read, so any call naming a handler of
  # any table (buttons, forms, dropdowns, commands) is a step around it.
  test "no module calls a table handler's acknowledgement, work or autocomplete by name",
       %{calls: calls} do
    handlers = table_handlers()

    assert callers(calls, &handler_callback?(&1, handlers)) == []
  end

  defp acting_person_resolution?({module, :resolve, arity}),
    do: module in [ActingPerson, :dynamic] and arity in [1, :unknown]

  defp acting_person_resolution?(_call), do: false

  defp resolution_use_case?({ResolveActingPerson, :run, arity}), do: arity in [2, :unknown]
  defp resolution_use_case?(_call), do: false

  defp interaction_response?({_module, function, _arity})
       when function in [:create_interaction_response, :create_interaction_response!],
       do: true

  defp interaction_response?({Nostrum.Api.Interaction, :create_response, _arity}), do: true
  defp interaction_response?(_call), do: false

  # A command handler's autocomplete is one of them: the interaction
  # handling answers an autocomplete with it, resolving no Person.
  defp handler_callback?({module, function, _arity}, handlers),
    do: module in handlers and function in [:acknowledgement, :handle, :autocomplete]

  defp table_handlers do
    button_handlers = for {_action, {handler, _event_tie}} <- ButtonRouter.routes(), do: handler
    modal_handlers = for {_action, {handler, _event_tie}} <- ModalRouter.routes(), do: handler
    select_handlers = for {_action, {handler, _event_tie}} <- SelectRouter.routes(), do: handler
    Enum.uniq(button_handlers ++ modal_handlers ++ select_handlers ++ Consumer.commands())
  end

  # The modules, sorted, that make a call `called?` picks.
  defp callers(calls, called?) do
    calls
    |> Enum.filter(fn {_caller, call} -> called?.(call) end)
    |> Enum.map(fn {caller, _call} -> caller end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # Every call each of the bot's modules makes, as {caller, {module,
  # function, arity}}, the module being :dynamic when the code holds it in
  # a variable, and the arity :unknown when `apply/3` gets an argument list
  # the code builds.
  defp bot_calls do
    {:ok, modules} = :application.get_key(:bot, :modules)
    Enum.flat_map(modules, fn module -> Enum.map(module_calls(module), &{module, &1}) end)
  end

  defp module_calls(module) do
    {:ok, {^module, [debug_info: {:debug_info_v1, backend, data}]}} =
      module |> :code.which() |> :beam_lib.chunks([:debug_info])

    {:ok, forms} = backend.debug_info(:erlang_v1, module, data, [])
    collect_calls(forms, [])
  end

  # `apply/3` with a literal function name is read as a call to that
  # function as well, its arity the length of a literal argument list, or
  # :unknown. Its module, as any call's, is :dynamic when not literal.
  defp collect_calls(
         {:call, _anno, {:remote, _, {:atom, _, :erlang}, {:atom, _, :apply}},
          [module, {:atom, _, function}, arguments]} = call,
         calls
       ) do
    collected = [{:erlang, :apply, 3}, {called_module(module), function, arity(arguments)}]
    call |> Tuple.to_list() |> collect_calls(collected ++ calls)
  end

  defp collect_calls(
         {:call, _anno, {:remote, _, module, {:atom, _, function}}, arguments} = call,
         calls
       ) do
    collected = [{called_module(module), function, length(arguments)} | calls]
    call |> Tuple.to_list() |> collect_calls(collected)
  end

  defp collect_calls(
         {:fun, _anno,
          {:function, {:atom, _, module}, {:atom, _, function}, {:integer, _, arity}}},
         calls
       ),
       do: [{module, function, arity} | calls]

  defp collect_calls(form, calls) when is_tuple(form),
    do: form |> Tuple.to_list() |> collect_calls(calls)

  defp collect_calls(forms, calls) when is_list(forms),
    do: Enum.reduce(forms, calls, &collect_calls/2)

  defp collect_calls(_form, calls), do: calls

  defp called_module({:atom, _anno, module}), do: module
  defp called_module(_module_expression), do: :dynamic

  defp arity(arguments, counted \\ 0)
  defp arity({nil, _anno}, counted), do: counted
  defp arity({:cons, _anno, _argument, more}, counted), do: arity(more, counted + 1)
  defp arity(_arguments_expression, _counted), do: :unknown
end
