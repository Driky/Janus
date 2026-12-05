defmodule Bot.Discord.Infrastructure.Consumer do
  @moduledoc """
  Receives the Discord gateway events Nostrum dispatches: logs the bot's
  connection state, registers the `/ping` and `/setup` slash commands,
  and answers them.

  On READY it also logs the settings of the bot's Discord application (see
  `Bot.Discord.Infrastructure.ApplicationFacts`), after registering the
  command, so a failed fetch only logs a warning.

  When `:test_guild_id` is set in the `:bot` application environment, the
  logs say whether the bot reached that guild, so a developer can check the
  bot is connected to their test guild, and `/ping` is registered there,
  where it shows up at once; otherwise it is registered globally.

  `/ping` is answered privately through
  `Bot.Discord.Infrastructure.PingReply`: first with a deferred response,
  then by editing it into the reply, with a Ping again button. Between the
  two it resolves the Person behind the member who acts, through
  `Bot.Discord.Infrastructure.ActingPerson`. `/setup` is answered the
  same way through `Bot.Discord.Infrastructure.SetupReply`, which locks
  the forum the admin picked and saves it on the server. A button click
  goes to
  `Bot.Discord.Infrastructure.ButtonRouter`, which routes it by its custom
  ID alone. Any other interaction, a select menu's included, is ignored. A
  refused Discord call is logged, never raised.

  It reaches Discord's REST API and the server through the modules in the
  `:bot` application's `:discord_api` and `:server` (see
  `config/config.exs`).
  """

  use Nostrum.Consumer

  alias Bot.Discord.Infrastructure.ApplicationFacts
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.PingReply
  alias Bot.Discord.Infrastructure.SetupReply
  alias Nostrum.Struct.Event.Ready
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User

  # Discord's interaction types for a slash command and for a message
  # component, and the component type of a button. Other components, such
  # as select menus, are not routed yet, so they fall through to Nostrum's
  # catch-all, which ignores them.
  @application_command 2
  @message_component 3
  @button 2

  # "Thinking...", seen only by the member who ran the command (interaction
  # response type 5, message flag EPHEMERAL), replaced once the answer is in.
  @deferred_private_response %{type: 5, data: %{flags: 64}}

  @ping_command %{
    name: "ping",
    description: "Check that the bot reaches the server",
    type: 1
  }

  # By default only members with Administrator see /setup
  # (default_member_permissions "8"), and only in a server (context 0). That
  # is a default: a server admin can give it to others under Server
  # Settings > Integrations, so the setup checks the member's admin rights
  # itself, and the server checks them again. Its one option is a channel (option type 7)
  # among the server's forums (channel type 15).
  @setup_command %{
    name: "setup",
    description: "Pick the forum channel where the bot posts events",
    type: 1,
    default_member_permissions: "8",
    contexts: [0],
    options: [
      %{
        type: 7,
        name: "forum",
        description:
          "The forum where the bot posts events; it gets locked so only the bot creates posts",
        required: true,
        channel_types: [15]
      }
    ]
  }

  @commands [@ping_command, @setup_command]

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
         %Interaction{type: @application_command, data: %{name: "ping"}} =
           interaction, _ws_state}
      ),
      do: answer_ping(interaction)

  def handle_event(
        {:INTERACTION_CREATE,
         %Interaction{type: @application_command, data: %{name: "setup"}} = interaction,
         _ws_state}
      ),
      do: SetupReply.answer(interaction, @deferred_private_response, "/setup interaction")

  def handle_event(
        {:INTERACTION_CREATE,
         %Interaction{type: @message_component, data: %{component_type: @button}} = interaction,
         _ws_state}
      ),
      do: ButtonRouter.route(interaction)

  defp test_guild_id, do: Application.get_env(:bot, :test_guild_id)

  defp answer_ping(interaction),
    do: PingReply.answer(interaction, @deferred_private_response, "/ping interaction")

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)

  # Guild commands show up at once, so a developer's test guild gets them
  # there; without one, as in production, they are global.
  defp register_commands(application_id, nil = _test_guild_id) do
    application_id
    |> discord_api().bulk_overwrite_global_commands(@commands)
    |> log_registration("globally")
  end

  defp register_commands(application_id, test_guild_id) do
    application_id
    |> discord_api().bulk_overwrite_guild_commands(test_guild_id, @commands)
    |> log_registration("in test guild #{test_guild_id}")
  end

  defp log_registration({:ok, _commands}, target),
    do: Logger.info("Registered the /ping and /setup commands #{target}.")

  defp log_registration({:error, reason}, target),
    do:
      Logger.error(
        "Could not register the /ping and /setup commands #{target}: #{inspect(reason)}"
      )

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
