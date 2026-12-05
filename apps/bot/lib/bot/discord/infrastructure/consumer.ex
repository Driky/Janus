defmodule Bot.Discord.Infrastructure.Consumer do
  @moduledoc """
  Receives the Discord gateway events Nostrum dispatches: logs the bot's
  connection state, registers the `/ping` slash command, and answers it.

  On READY it also logs the settings of the bot's Discord application (see
  `Bot.Discord.Infrastructure.ApplicationFacts`), after registering the
  command, so a failed fetch only logs a warning.

  When `:test_guild_id` is set in the `:bot` application environment, the
  logs say whether the bot reached that guild, so a developer can check the
  bot is connected to their test guild, and `/ping` is registered there,
  where it shows up at once; otherwise it is registered globally.

  `/ping` is answered privately: first with a deferred response, since the
  server may take up to the ping's timeout and Discord drops an interaction
  not answered within 3 seconds, then by editing that response into the
  reply of `Bot.Discord.Application.PingServer`. Once the response is
  deferred it is always edited: a ping that raises, exits or throws is
  logged as an error and answered with the failure reply. Any other
  interaction is ignored.

  Between the deferral and the ping, it resolves the Person behind the
  member who acts (`Bot.Discord.Application.ResolveActingPerson`, with the
  member translated by `Bot.Discord.Infrastructure.ActingMember`), the step
  every interaction it handles starts with. A Person registered by this
  interaction is logged at info, by ID only. A failure is logged as a
  warning and a crash as an error, and the interaction goes on: the
  `/ping` reply does not depend on its outcome. It does wait for it: the
  resolution and the ping each have the server client's 3 second timeout,
  one after the other, so when the server hangs the `Down` reply comes
  after about 6 seconds. That is fine, since Discord lets the bot edit a
  deferred response for 15 minutes.

  A refused Discord call is logged, never raised.

  It reaches Discord's REST API and the server through the modules in the
  `:bot` application's `:discord_api` and `:server` (see
  `config/config.exs`).
  """

  use Nostrum.Consumer

  alias Bot.Discord.Application.PingServer
  alias Bot.Discord.Application.ResolveActingPerson
  alias Bot.Discord.Domain.ServerPing
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.ApplicationFacts
  alias Nostrum.Struct.Event.Ready
  alias Nostrum.Struct.Guild
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.User

  # Discord's interaction type for a slash command.
  @application_command 2

  # "Thinking...", seen only by the member who ran the command (interaction
  # response type 5, message flag EPHEMERAL), replaced once the answer is in.
  @deferred_private_response %{type: 5, data: %{flags: 64}}

  @ping_command %{
    name: "ping",
    description: "Check that the bot reaches the server",
    type: 1
  }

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

  defp test_guild_id, do: Application.get_env(:bot, :test_guild_id)

  defp answer_ping(interaction) do
    case discord_api().create_interaction_response(interaction, @deferred_private_response) do
      {:ok} ->
        resolve_acting_person(interaction)
        ping_and_edit_reply(interaction)

      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} ->
        resolve_acting_person(interaction)
        ping_and_edit_reply(interaction)

      {:error, reason} ->
        Logger.error(
          "Could not acknowledge the /ping interaction #{interaction.id}: #{inspect(reason)}"
        )
    end
  end

  # The first step of every interaction the bot handles, once Discord's
  # 3 seconds are no longer running: the Person behind the member who acts.
  # Whatever happens here, the interaction goes on: a failure or a crash is
  # logged, never raised, and the command's own answer does not change.
  defp resolve_acting_person(interaction) do
    member = ActingMember.from_interaction(interaction)

    case ResolveActingPerson.run(server(), member) do
      {:ok, %{person_id: person_id, created?: true}} ->
        Logger.info(
          "Registered Person #{person_id} for the member acting in interaction #{interaction.id}."
        )

      {:ok, %{created?: false}} ->
        :ok

      # The server client logged the cause; this line says which interaction
      # went on without its Person.
      {:error, reason} ->
        Logger.warning(
          "Went on with interaction #{interaction.id} without the acting Person: " <>
            "resolving it failed (#{inspect(reason)})."
        )
    end
  catch
    kind, reason ->
      crash = format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Resolving the acting Person of interaction #{interaction.id} crashed: #{crash}"
      )
  end

  # Exception.format/3 prints the arguments a stack frame carries, as the top
  # frame of a FunctionClauseError does, and the interaction holds the
  # member's names: each frame shows its function's arity instead.
  defp format_without_arguments(kind, reason, stacktrace) do
    frames =
      Enum.map(stacktrace, fn
        {module, function, args, location} when is_list(args) ->
          {module, function, length(args), location}

        frame ->
          frame
      end)

    Exception.format_banner(kind, reason, frames) <> "\n" <> Exception.format_stacktrace(frames)
  end

  defp ping_and_edit_reply(interaction) do
    reply = ping_reply(interaction)
    edit_reply(interaction, reply)
  end

  # Once the response is deferred, Discord shows the bot thinking until it
  # is edited, so a crash in the use case or the server port still ends in
  # the failure reply.
  defp ping_reply(interaction) do
    PingServer.run(server())
  catch
    kind, reason ->
      crash = Exception.format(kind, reason, __STACKTRACE__)
      Logger.error("The ping for the /ping interaction #{interaction.id} crashed: #{crash}")
      ServerPing.reply(:failed)
  end

  defp edit_reply(interaction, reply) do
    case discord_api().edit_interaction_response(interaction, %{content: reply}) do
      {:ok, _message} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "Could not edit the response to the /ping interaction #{interaction.id}: " <>
            inspect(reason)
        )
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)

  # Guild commands show up at once, so a developer's test guild gets them
  # there; without one, as in production, they are global.
  defp register_commands(application_id, nil = _test_guild_id) do
    application_id
    |> discord_api().bulk_overwrite_global_commands([@ping_command])
    |> log_registration("globally")
  end

  defp register_commands(application_id, test_guild_id) do
    application_id
    |> discord_api().bulk_overwrite_guild_commands(test_guild_id, [@ping_command])
    |> log_registration("in test guild #{test_guild_id}")
  end

  defp log_registration({:ok, _commands}, target),
    do: Logger.info("Registered the /ping command #{target}.")

  defp log_registration({:error, reason}, target),
    do: Logger.error("Could not register the /ping command #{target}: #{inspect(reason)}")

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
