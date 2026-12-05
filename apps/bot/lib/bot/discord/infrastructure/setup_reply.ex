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
  through `Bot.Discord.Infrastructure.ActingPerson`; the setup does not
  depend on the outcome.
  """

  alias Bot.Discord.Application.SetUpForum
  alias Bot.Discord.Domain.ForumSetup
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.ForumChannels
  alias Bot.Discord.Infrastructure.SetupCommand
  alias Nostrum.Struct.Interaction

  @doc """
  Acknowledges `interaction` with `deferred_response`, sets up the picked
  forum and edits the response into the reply. `subject` names the
  interaction in the log, such as `"/setup interaction"`.
  """
  @spec answer(Interaction.t(), map(), String.t()) :: :ok
  def answer(interaction, deferred_response, _subject) do
    {:ok} = discord_api().create_interaction_response(interaction, deferred_response)
    ActingPerson.resolve(interaction)
    outcome = SetUpForum.run(ForumChannels, server(), SetupCommand.request(interaction))

    {:ok, _message} =
      discord_api().edit_interaction_response(interaction, %{content: ForumSetup.reply(outcome)})

    :ok
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
