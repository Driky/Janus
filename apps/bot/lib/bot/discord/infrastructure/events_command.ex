defmodule Bot.Discord.Infrastructure.EventsCommand do
  @moduledoc """
  The handler of `/events`, which lists the events of the Discord server
  it runs in, privately (`Bot.Discord.Domain.EventList`). The command is
  acknowledged with a deferred private reply, then, with the Person
  resolved, the first page of the list is read from the server for them
  and the reply edited to show it
  (`Bot.Discord.Infrastructure.EventListMessage`), its dropdown and
  buttons included.

  The reply says instead that the events could not be shown
  (`Bot.Discord.Domain.EventList.not_shown/1`) when the server could not
  be reached or failed or the Person could not be resolved
  (`:unavailable`), the server refused (`:rejected`), or the bot crashed
  reading the list or drawing it (`:crashed`, logged without its
  arguments), ending refused with that reason. Running it again is safe:
  the list only reads. A reply Discord refuses, or whose call crashes, is
  logged.
  """

  @behaviour Bot.Discord.Infrastructure.CommandHandler

  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.EventListMessage

  require Logger

  # Anyone may list the events they may see, but only in a Discord server
  # (context 0): the list is a Discord server's.
  @definition %{
    name: "events",
    description: "List the events of this Discord server, with your status in each",
    type: 1,
    contexts: [0]
  }

  @impl CommandHandler
  def definition, do: @definition

  @impl CommandHandler
  def acknowledgement(_interaction),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl CommandHandler
  def handle(interaction, {:resolved, _member, person}) do
    %{server_id: server_id} = ActingMember.ids(interaction)

    case shown(interaction, server_id, person) do
      {:ok, edit} ->
        edit_reply(interaction, edit, :done)

      {:error, reason} ->
        say_not_shown(interaction, reason)
    end
  end

  # Without the Person, there is no list to read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, {:unresolved, _member}), do: say_not_shown(interaction, :unavailable)
  def handle(interaction, :error), do: say_not_shown(interaction, :crashed)

  # Reading the list and drawing it are the risky steps: a crash of
  # either still gets the member an answer, and is logged without the
  # arguments its stack frames carry.
  defp shown(interaction, server_id, person) do
    with {:ok, page} <- server().list_events(server_id, person.person_id, :first),
         do: {:ok, page |> EventList.card(:first) |> EventListMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Showing the event list of the /events interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp say_not_shown(interaction, reason),
    do: edit_reply(interaction, %{content: EventList.not_shown(reason)}, {:refused, reason})

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the /events interaction #{interaction.id} " <>
            "with the event list: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the /events interaction " <>
            "#{interaction.id} with the event list crashed, so whether Discord got it is " <>
            "unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
