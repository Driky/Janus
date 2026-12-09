defmodule Bot.Discord.Infrastructure.SetupCommand do
  @moduledoc """
  The handler of `/setup`, with which a Discord server admin picks the forum
  the bot posts events in. It acknowledges the command with a deferred
  private response, since locking the forum takes several Discord calls and
  one to the server, and Discord drops an interaction not answered within 3
  seconds; then, once `Bot.Discord.Infrastructure.InteractionHandling` has
  resolved the acting Person, it edits that response into the reply of
  `Bot.Discord.Domain.ForumSetup` for how
  `Bot.Discord.Application.SetUpForum` went.

  It sets up the forum for the member that resolving the Person read,
  whatever the Person's resolution gave. When resolving crashed, which
  `Bot.Discord.Infrastructure.ActingPerson` logs, there is no member, and
  the reply is the crash reply.

  Once the response is deferred it is always edited: a setup that raises,
  exits or throws is logged as an error, without the arguments its stack
  frames carry, and answered with the crash reply.
  """

  @behaviour Bot.Discord.Infrastructure.CommandHandler

  alias Bot.Discord.Application.SetUpForum
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.ForumChannels
  alias Bot.Discord.Infrastructure.ForumThreads
  alias Bot.Discord.Infrastructure.SetupRequest

  require Logger

  @subject "/setup interaction"

  # By default only members with Administrator see /setup
  # (default_member_permissions "8"), and only in a Discord server (context
  # 0). That is a default: a Discord server admin can give it to others
  # under Server Settings > Integrations, so the setup checks the member's
  # admin rights itself, and the server checks them again. Its one option
  # is a channel (option type 7) among the Discord server's forums (channel
  # type 15).
  @definition %{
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

  @impl CommandHandler
  def definition, do: @definition

  # Locking the forum takes several Discord calls and one to the server.
  @impl CommandHandler
  def acknowledgement(_interaction),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  # The forum is set up for the member that resolving the acting Person
  # read, whether the server resolved their Person or not; when resolving
  # crashed there is no member, and the reply is the crash reply.
  @impl CommandHandler
  def handle(interaction, {:resolved, member, _person}),
    do: edit_reply(interaction, set_up(interaction, member))

  def handle(interaction, {:unresolved, member}),
    do: edit_reply(interaction, set_up(interaction, member))

  def handle(interaction, :error), do: edit_reply(interaction, :crashed)

  defp edit_reply(interaction, outcome) do
    log_failure(outcome, interaction)

    edit = %{content: ForumSetup.reply(outcome)}

    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer(outcome)

      {:error, reason} ->
        Logger.error(
          "Could not edit the response to the #{@subject} #{interaction.id}: #{inspect(reason)}"
        )

        {:answer_failed, answer(outcome)}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the response to the #{@subject} #{interaction.id} " <>
            "crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, answer(outcome)}
    end
  end

  defp set_up(interaction, member) do
    SetUpForum.run(
      ForumChannels,
      ForumThreads,
      server(),
      SetupRequest.request(interaction, member)
    )
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The setup for the #{@subject} #{interaction.id} crashed: #{crash}")
      :crashed
  end

  # How the reply answered the member: the forum locked, or why not, named
  # by the outcome's tag alone (the warning below keeps the rest).
  defp answer({:locked, _forum_id, _post_id}), do: :done
  defp answer(:crashed), do: {:refused, :crashed}
  defp answer(refusal), do: {:refused, elem(refusal, 0)}

  # A success needs no line, and a crash has its own. The reply tells the
  # member who ran /setup what to do; the log keeps the whole outcome,
  # such as Discord's error for a refusal the reply does not detail.
  defp log_failure({:locked, _forum_id, _post_id}, _interaction), do: :ok
  defp log_failure(:crashed, _interaction), do: :ok

  defp log_failure(outcome, interaction) do
    forum_id = elem(outcome, 1)

    Logger.warning(
      "Setting up forum #{forum_id} for the #{@subject} #{interaction.id} failed: " <>
        inspect(outcome)
    )
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
