defmodule Bot.Discord.Infrastructure.Consumer do
  @moduledoc """
  Receives the Discord gateway events Nostrum dispatches: logs the bot's
  connection state, registers the slash commands, and hands each
  interaction to its handler.

  On READY it registers the commands of its command table, exactly those,
  in one bulk overwrite, then logs the settings of the bot's Discord
  application (see `Bot.Discord.Infrastructure.ApplicationFacts`), after
  registering the commands, so a failed fetch only logs a warning.

  When `:test_guild_id` is set in the `:bot` application environment, the
  logs say whether the bot reached that guild, so a developer can check the
  bot is connected to their test guild, and the commands are registered
  there, where they show up at once; otherwise they are registered
  globally.

  The command table holds one `Bot.Discord.Infrastructure.CommandHandler`
  per command, `Bot.Discord.Infrastructure.PingCommand` for `/ping`,
  `Bot.Discord.Infrastructure.SetupCommand` for `/setup`,
  `Bot.Discord.Infrastructure.EventCommand` for `/event` and
  `Bot.Discord.Infrastructure.EventsCommand` for `/events`, checked once the
  consumer is compiled. A slash command is run through its handler, looked up
  by the command's name, and for a command with subcommands by a subcommand
  its definition declares too (`Bot.Discord.Infrastructure.CommandInvocation`),
  by `Bot.Discord.Infrastructure.InteractionHandling`, which acknowledges it,
  resolves the acting Person and then calls the handler. A command with no
  handler, such as one an older version left registered, is logged as a
  warning and otherwise ignored, and so is a subcommand no handler declares,
  such as one a newer version registered: during a rolling deploy both
  bots get every interaction, and the newer one answers it. An
  autocomplete of a command's option goes to the handler of that command,
  found the same way, through
  `Bot.Discord.Infrastructure.InteractionHandling.run_autocomplete/3`,
  which answers it with the handler's choices, resolving no Person, when
  that handler implements `autocomplete/1` and its definition marks the
  focused option for it; any other, such as one a newer version marked,
  is logged as a warning and left unanswered, as a command with no
  handler is. A button click
  goes to `Bot.Discord.Infrastructure.ButtonRouter`, which routes it by its
  custom ID alone, and a form's submission to
  `Bot.Discord.Infrastructure.ModalRouter`, which routes it by the form's
  custom ID the same way, and a pick in a dropdown (a string select) to
  `Bot.Discord.Infrastructure.SelectRouter`, which routes it by the
  dropdown's custom ID the same way. Any other interaction is ignored. A refused Discord call is logged, never raised.

  Every command, autocomplete, click, form submission and pick it hands on runs inside
  `Bot.Discord.Infrastructure.InteractionLog`, which logs how it ended,
  an unhandled command included (`{:not_acknowledged, :no_handler}`).

  It reaches Discord's REST API and the server through the modules in the
  `:bot` application's `:discord_api` and `:server` (see
  `config/config.exs`).
  """

  @behaviour Nostrum.Consumer

  require Logger

  alias Bot.Discord.Infrastructure.ApplicationFacts
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.CommandInvocation
  alias Bot.Discord.Infrastructure.EventCommand
  alias Bot.Discord.Infrastructure.EventsCommand
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionLog
  alias Bot.Discord.Infrastructure.ModalRouter
  alias Bot.Discord.Infrastructure.PingCommand
  alias Bot.Discord.Infrastructure.SelectRouter
  alias Bot.Discord.Infrastructure.SetupCommand
  alias Nostrum.Struct.Event.Ready
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User

  # Discord's interaction types for a slash command, a message component
  # and a form's submission, and the component types of a button and a
  # string select. Other components are not routed, so they fall through
  # to the last clause, which ignores them.
  @application_command 2
  @message_component 3
  @button 2
  @string_select 3
  @application_command_autocomplete 4
  @modal_submit 5

  # Each slash command's handler. The bot registers exactly these commands,
  # and answers each through its handler, a CommandHandler, which it runs
  # through InteractionHandling, which acknowledges the command and
  # resolves the acting Person before it calls the handler. A module that
  # is no CommandHandler, or two handlers of one command name, fail the
  # build: __after_verify__/1 checks the table once every module is
  # compiled, which, unlike a check in the module body, does not make the
  # consumer recompile whenever a handler or what it calls changes. The
  # definitions are read at runtime for the same reason.
  @command_handlers [PingCommand, SetupCommand, EventCommand, EventsCommand]

  @after_verify __MODULE__

  @doc false
  @spec __after_verify__(module()) :: :ok
  def __after_verify__(_module) do
    Enum.each(@command_handlers, &InteractionHandling.ensure_handler!(&1, CommandHandler))
    _handlers = CommandHandler.ensure_distinct_names!(@command_handlers)
    :ok
  end

  @doc "The slash commands' handlers, each a `Bot.Discord.Infrastructure.CommandHandler`."
  # Dialyzer infers the table's own modules and reports the spec below as
  # wider than the code. The spec states what the table holds.
  @dialyzer {:no_underspecs, commands: 0}
  @spec commands() :: [module(), ...]
  def commands, do: @command_handlers

  @impl Nostrum.Consumer
  def handle_event({:READY, %Ready{} = ready, _ws_state}) do
    bot_name = User.full_name(ready.user)
    guild_ids = Enum.map(ready.guilds, & &1.id)
    guild_list = guild_list(guild_ids)
    ready_line = "Discord bot ready as #{bot_name}. Guilds: #{guild_list}."

    log_ready(ready_line, test_guild_id(), guild_ids)
    register_commands(ready.application.id, test_guild_id())
    log_application()
  end

  def handle_event({event_name, %Guild{} = guild, _ws_state})
      when event_name in [:GUILD_AVAILABLE, :GUILD_CREATE] do
    guild_kind = guild_kind(guild.id, test_guild_id())
    Logger.info("Connected to #{guild_kind} #{guild.name} (#{guild.id}).")
  end

  def handle_event(
        {:INTERACTION_CREATE,
         %Interaction{type: @application_command, data: %{name: name}} =
           interaction, _ws_state}
      ) do
    InteractionLog.run(interaction, fn ->
      case Enum.find(@command_handlers, &handles?(&1.definition(), interaction.data)) do
        nil -> log_unhandled_command(interaction)
        handler -> InteractionHandling.run_command(handler, interaction, name)
      end
    end)
  end

  # An autocomplete goes to the handler of the command it is for, found as
  # a command's is, which answers it with its choices.
  def handle_event(
        {:INTERACTION_CREATE,
         %Interaction{type: @application_command_autocomplete, data: %{name: name}} =
           interaction, _ws_state}
      ) do
    InteractionLog.run(interaction, fn ->
      focused = CommandInvocation.focused_option(interaction.data)

      case Enum.find(@command_handlers, &suggests?(&1, interaction.data, focused)) do
        nil -> log_unhandled_autocomplete(interaction, focused)
        handler -> InteractionHandling.run_autocomplete(handler, interaction, name)
      end
    end)
  end

  def handle_event(
        {:INTERACTION_CREATE,
         %Interaction{type: @message_component, data: %{component_type: @button}} = interaction,
         _ws_state}
      ),
      do: InteractionLog.run(interaction, fn -> ButtonRouter.route(interaction) end)

  def handle_event(
        {:INTERACTION_CREATE,
         %Interaction{type: @message_component, data: %{component_type: @string_select}} =
           interaction, _ws_state}
      ),
      do: InteractionLog.run(interaction, fn -> SelectRouter.route(interaction) end)

  def handle_event(
        {:INTERACTION_CREATE, %Interaction{type: @modal_submit} = interaction, _ws_state}
      ),
      do: InteractionLog.run(interaction, fn -> ModalRouter.route(interaction) end)

  # Nostrum hands the consumer every gateway event its intents bring, and
  # every interaction: those the bot has no use for, such as a channel
  # created or a component it does not route, are ignored.
  def handle_event(_event), do: :ok

  # A handler takes the command its definition names, and of a command
  # with subcommands only those its definition declares: a newer version
  # may have registered one this version does not know.
  defp handles?(%{name: name} = definition, %{name: name} = data) do
    case declared_subcommands(definition) do
      [] -> true
      subcommands -> CommandInvocation.subcommand(data) in subcommands
    end
  end

  defp handles?(_definition, _data), do: false

  defp declared_subcommands(definition) do
    subcommand_type = CommandInvocation.subcommand_type()

    for %{type: ^subcommand_type, name: name} <- Map.get(definition, :options, []), do: name
  end

  # A handler suggests for an option its definition marks for autocomplete,
  # in a command and subcommand it takes, and only when it answers
  # autocompletes at all: a newer version may have marked one this
  # version does not suggest for.
  defp suggests?(handler, data, focused) do
    definition = handler.definition()

    # The table walk test already fails for a marked option whose handler
    # cannot answer, so the last check, function_exported?, guards a build
    # that skipped it.
    handles?(definition, data) and focused != nil and
      CommandInvocation.autocompletes?(definition, focused) and
      function_exported?(Code.ensure_loaded!(handler), :autocomplete, 1)
  end

  # Left to a newer version, as a command with no handler is. It names the
  # option by its name, never what the member typed in it.
  defp log_unhandled_autocomplete(interaction, focused) do
    command = CommandInvocation.logged_name(interaction.data)
    option = focused |> option_name() |> inspect(printable_limit: 32, limit: 10)

    Logger.warning(
      "The autocomplete interaction #{interaction.id} is ignored: the bot suggests nothing " <>
        "for the option #{option} of the command #{command}."
    )

    {:not_acknowledged, :no_handler}
  end

  defp option_name({_path, name}), do: name
  defp option_name(nil = _none_focused), do: nil

  # A command the bot no longer registers, such as one an older version
  # left registered, still reaches it, and so does a subcommand a newer
  # version registered. It is named with its subcommand, if any, capped as
  # Discord caps them (`CommandInvocation.logged_name/1`).
  defp log_unhandled_command(interaction) do
    command = CommandInvocation.logged_name(interaction.data)

    Logger.warning(
      "The command interaction #{interaction.id} is ignored: the bot has no handler for " <>
        "the command #{command}."
    )

    {:not_acknowledged, :no_handler}
  end

  defp test_guild_id, do: Application.get_env(:bot, :test_guild_id)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)

  # Guild commands show up at once, so a developer's test guild gets them
  # there; without one, as in production, they are global.
  defp register_commands(application_id, nil = _test_guild_id) do
    application_id
    |> discord_api().bulk_overwrite_global_commands(command_definitions())
    |> log_registration("globally")
  end

  defp register_commands(application_id, test_guild_id) do
    application_id
    |> discord_api().bulk_overwrite_guild_commands(test_guild_id, command_definitions())
    |> log_registration("in test guild #{test_guild_id}")
  end

  defp log_registration({:ok, _commands}, target),
    do: Logger.info("Registered the #{command_list()} commands #{target}.")

  defp log_registration({:error, reason}, target),
    do:
      Logger.error(
        "Could not register the #{command_list()} commands #{target}: #{inspect(reason)}"
      )

  # The registered commands by name, such as "/ping and /setup".
  defp command_list do
    names = Enum.map(command_definitions(), &"/#{&1.name}")
    {first_names, [last_name]} = Enum.split(names, -1)

    case first_names do
      [] -> last_name
      _more -> Enum.join(first_names, ", ") <> " and " <> last_name
    end
  end

  defp command_definitions, do: Enum.map(@command_handlers, & &1.definition())

  # After the command registration, so that a failed fetch never delays it.
  defp log_application do
    case discord_api().fetch_application() do
      {:ok, application} ->
        application |> ApplicationFacts.describe() |> log_application_facts()

      {:error, reason} ->
        Logger.warning("Could not fetch the Discord application's settings: #{inspect(reason)}")
    end
  end

  defp log_application_facts({:ok, line}), do: Logger.info(line)

  # Never the answer itself, which holds more than these facts.
  defp log_application_facts({:error, :missing_settings}) do
    Logger.warning(
      "Could not read the Discord application's settings: the answer lacks one of " <>
        "id, name, bot_public, bot_require_code_grant, flags and team."
    )
  end

  defp guild_kind(test_guild_id, test_guild_id), do: "test guild"
  defp guild_kind(_guild_id, _test_guild_id), do: "guild"

  defp guild_list([]), do: "none"
  defp guild_list(guild_ids), do: Enum.join(guild_ids, ", ")

  defp log_ready(ready_line, nil = _test_guild_id, _guild_ids), do: Logger.info(ready_line)

  defp log_ready(ready_line, test_guild_id, guild_ids) do
    if test_guild_id in guild_ids do
      Logger.info("#{ready_line} Test guild #{test_guild_id} is among them.")
    else
      Logger.warning(
        "#{ready_line} Test guild #{test_guild_id} is not among them: invite the bot to it."
      )
    end
  end
end
