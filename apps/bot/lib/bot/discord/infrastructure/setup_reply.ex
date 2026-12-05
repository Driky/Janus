defmodule Bot.Discord.Infrastructure.SetupReply do
  @moduledoc """
  Answers `/setup`, with which a server admin picks the forum the bot posts
  events in: acknowledges the interaction with a deferred private
  response, since locking the forum takes several Discord calls and one to
  the server, and Discord drops an interaction not answered within 3
  seconds, then edits that response into the reply of
  `Bot.Discord.Domain.ForumSetup` for how
  `Bot.Discord.Application.SetUpForum` went.

  Between the two it resolves the Person behind the member who acts,
  through `Bot.Discord.Infrastructure.ActingPerson`, and sets up the forum
  for the member that step read, whatever the Person's resolution gave.
  When that step crashed, which it logs, there is no member, and the reply
  is the crash reply.

  Once the response is deferred it is always edited: a setup that raises,
  exits or throws is logged as an error, without the arguments its stack
  frames carry, and answered with the crash reply.
  """

  alias Bot.Discord.Application.SetUpForum
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.ForumChannels
  alias Bot.Discord.Infrastructure.ForumThreads
  alias Bot.Discord.Infrastructure.SetupCommand
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  Acknowledges `interaction` with `deferred_response`, sets up the picked
  forum and edits the response into the reply. `subject` names the
  interaction in the log, such as `"/setup interaction"`.
  """
  @spec answer(Interaction.t(), map(), String.t()) :: :ok
  def answer(interaction, deferred_response, subject) do
    case discord_api().create_interaction_response(interaction, deferred_response) do
      {:ok} ->
        set_up_and_edit_reply(interaction, subject)

      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} ->
        set_up_and_edit_reply(interaction, subject)

      {:error, reason} ->
        Logger.error("Could not acknowledge the #{subject} #{interaction.id}: #{inspect(reason)}")
    end
  end

  defp set_up_and_edit_reply(interaction, subject) do
    outcome =
      case ActingPerson.resolve(interaction) do
        {:ok, member} -> set_up(interaction, member, subject)
        :error -> :crashed
      end

    log_failure(outcome, interaction, subject)

    edit = %{content: ForumSetup.reply(outcome)}

    case discord_api().edit_interaction_response(interaction, edit) do
      {:ok, _message} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "Could not edit the response to the #{subject} #{interaction.id}: #{inspect(reason)}"
        )
    end
  end

  defp set_up(interaction, member, subject) do
    SetUpForum.run(
      ForumChannels,
      ForumThreads,
      server(),
      SetupCommand.request(interaction, member)
    )
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The setup for the #{subject} #{interaction.id} crashed: #{crash}")
      :crashed
  end

  # A success needs no line, and a crash has its own. The reply tells the
  # admin what to do; the log keeps the whole outcome, such as Discord's
  # error for a refusal the reply does not detail.
  defp log_failure({:locked, _forum_id, _post_id}, _interaction, _subject), do: :ok
  defp log_failure(:crashed, _interaction, _subject), do: :ok

  defp log_failure(outcome, interaction, subject) do
    forum_id = elem(outcome, 1)

    Logger.warning(
      "Setting up forum #{forum_id} for the #{subject} #{interaction.id} failed: " <>
        inspect(outcome)
    )
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
