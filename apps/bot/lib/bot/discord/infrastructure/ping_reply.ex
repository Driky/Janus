defmodule Bot.Discord.Infrastructure.PingReply do
  @moduledoc """
  Answers a ping, asked for with `/ping` or with the Ping again button:
  acknowledges the interaction with a deferred response, since the server
  may take up to the ping's timeout and Discord drops an interaction not
  answered within 3 seconds, then edits that response into the reply of
  `Bot.Discord.Application.PingServer`, with the Ping again button of
  `Bot.Discord.Infrastructure.PingButton`.

  Between the two it resolves the Person behind the member who acts,
  through `Bot.Discord.Infrastructure.ActingPerson`; the reply does not
  depend on the outcome.

  Once the response is deferred it is always edited: a ping that raises,
  exits or throws is logged as an error, without the arguments its stack
  frames carry (see `Bot.Discord.Infrastructure.Crash`), and answered with
  the failure reply. A refused Discord call is logged, never raised.
  """

  alias Bot.Discord.Application.PingServer
  alias Bot.Discord.Domain.ServerPing
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.PingButton
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  Acknowledges `interaction` with `deferred_response`, pings the server and
  edits the response into the reply. `subject` names the interaction in
  the log, such as `"/ping interaction"`. In between, it resolves the
  acting Person.
  """
  @spec answer(Interaction.t(), map(), String.t()) :: :ok
  def answer(interaction, deferred_response, subject) do
    case discord_api().create_interaction_response(interaction, deferred_response) do
      {:ok} ->
        _resolution = ActingPerson.resolve(interaction)
        ping_and_edit_reply(interaction, subject)

      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} ->
        _resolution = ActingPerson.resolve(interaction)
        ping_and_edit_reply(interaction, subject)

      {:error, reason} ->
        Logger.error("Could not acknowledge the #{subject} #{interaction.id}: #{inspect(reason)}")
    end
  end

  @doc """
  Pings the server and edits the response to `interaction`, already
  acknowledged, into the reply. `subject` names the interaction in the
  log, such as `"/ping interaction"`.
  """
  @spec ping_and_edit(Interaction.t(), String.t()) :: :ok
  def ping_and_edit(interaction, subject), do: ping_and_edit_reply(interaction, subject)

  defp ping_and_edit_reply(interaction, subject) do
    reply = ping_reply(interaction, subject)
    edit_reply(interaction, reply, subject)
  end

  # Once the response is deferred, it holds no answer to this ping until it
  # is edited: a /ping shows the bot thinking, and a Ping again click's
  # reply still shows the previous answer. So a crash in the use case or
  # the server port still ends in the failure reply.
  defp ping_reply(interaction, subject) do
    PingServer.run(server())
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The ping for the #{subject} #{interaction.id} crashed: #{crash}")
      ServerPing.reply(:failed)
  end

  defp edit_reply(interaction, reply, subject) do
    edit = %{content: reply, components: PingButton.components()}

    case discord_api().edit_interaction_response(interaction, edit) do
      {:ok, _message} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "Could not edit the response to the #{subject} #{interaction.id}: " <>
            inspect(reason)
        )
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
