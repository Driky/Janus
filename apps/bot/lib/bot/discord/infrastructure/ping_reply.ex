defmodule Bot.Discord.Infrastructure.PingReply do
  @moduledoc """
  Answers a ping, asked for with `/ping` (`Bot.Discord.Infrastructure.PingCommand`)
  or with the Ping again button (`Bot.Discord.Infrastructure.PingButton`),
  once the interaction is acknowledged with a deferred response and the
  acting Person resolved (see `Bot.Discord.Infrastructure.InteractionHandling`):
  pings the server and edits that response into the reply of
  `Bot.Discord.Application.PingServer`, with the Ping again button. The
  reply does not depend on how resolving the Person went.

  Once the response is deferred it is always edited: a ping that raises,
  exits or throws is logged as an error, without the arguments its stack
  frames carry (see `Bot.Discord.Infrastructure.Crash`), and answered with
  the failure reply. A refused Discord call is logged, never raised.
  """

  alias Bot.Discord.Application.PingServer
  alias Bot.Discord.Domain.ServerPing
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.PingButton
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  Pings the server and edits the response to `interaction`, already
  acknowledged, into the reply. `subject` names the interaction in the
  log, such as `"/ping interaction"`.
  """
  @spec ping_and_edit(Interaction.t(), String.t()) :: InteractionOutcome.work()
  def ping_and_edit(interaction, subject) do
    {reply, answer} = ping_reply(interaction, subject)
    edit_reply(interaction, reply, answer, subject)
  end

  # Once the response is deferred, it holds no answer to this ping until it
  # is edited: a /ping shows the bot thinking, and a Ping again click's
  # reply still shows the previous answer. So a crash in the use case or
  # the server port still ends in the failure reply.
  # A ping the server failed is answered all the same: telling whether the
  # server is up is the work. A crash is answered as a failed ping, and
  # ends refused.
  defp ping_reply(interaction, subject) do
    {PingServer.run(server()), :done}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The ping for the #{subject} #{interaction.id} crashed: #{crash}")
      {ServerPing.reply(:failed), {:refused, :crashed}}
  end

  defp edit_reply(interaction, reply, answer, subject) do
    edit = %{content: reply, components: PingButton.components()}

    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, reason} ->
        Logger.error(
          "Could not edit the response to the #{subject} #{interaction.id}: " <>
            inspect(reason)
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the response to the #{subject} #{interaction.id} " <>
            "crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
