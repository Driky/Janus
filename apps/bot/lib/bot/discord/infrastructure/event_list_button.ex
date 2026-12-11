defmodule Bot.Discord.Infrastructure.EventListButton do
  @moduledoc """
  The handler of the buttons under the event list (see
  `Bot.Discord.Domain.EventList`): Older (`list_older_events:<event_id>`),
  which shows the events drafted right before the oldest event of the
  page it sits under, and Newer (`list_newer_events:<event_id>`), which
  shows those drafted right after its newest, and Refresh
  (`refresh_event_list`, tied to no event), which shows the first page
  again. The list is a private card, a snapshot, so a click
  reads the page from the server at click time, for the Person who
  clicked, and redraws the list in place: it is acknowledged with a
  deferred update (type 6) of the message the button sits on. A page
  paged to that holds no event says there are no more events this way.

  When the server could not be reached, failed or refused, the Person
  could not be resolved (`:unavailable`, `:rejected`), or the bot crashed
  reading the page or drawing the list (`:crashed`, logged without its
  arguments), the list stays as it was, still true as of its last draw,
  and a private follow-up says it was not updated and what may fix it
  (`Bot.Discord.Domain.EventList.not_redrawn/1`). An edit or follow-up
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.EventListMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    %{server_id: server_id} = ActingMember.ids(interaction)
    which = which(ButtonId.action(button_id), ButtonId.event_id(button_id))

    case redrawn(interaction, server_id, person, which) do
      {:ok, edit} ->
        redraw(interaction, edit)

      {:error, reason} ->
        say_not_redrawn(interaction, reason)
    end
  end

  # Without the Person, the list cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_redrawn(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_redrawn(interaction, :crashed)

  # Reading the page and drawing the list are the risky steps: a crash of
  # either leaves the list as it was, with a private notice.
  defp redrawn(interaction, server_id, person, which) do
    with {:ok, page} <- server().list_events(server_id, person.person_id, which),
         do: {:ok, page |> EventList.card(card_of(which)) |> EventListMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Redrawing the event list of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # The click is a new interaction, so Discord lets the bot edit the list
  # for 15 minutes from now, however old the list is.
  defp redraw(interaction, edit) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        :done

      {:error, why} ->
        Logger.error(
          "Could not redraw the event list of the button interaction #{interaction.id}: " <>
            inspect(why)
        )

        {:answer_failed, :done}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the event list of the button interaction " <>
            "#{interaction.id} crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, :done}
    end
  end

  # The list stays as it was, still true as of its last draw: a private
  # message beside it says it did not change. Editing the list instead
  # would drop the events it shows for an error.
  defp say_not_redrawn(interaction, reason) do
    message = %{content: EventList.not_redrawn(reason), flags: 64}

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        {:refused, reason}

      {:ok, _message} ->
        {:refused, reason}

      {:error, why} ->
        Logger.error(
          "Could not say that the event list of the button interaction #{interaction.id} " <>
            "was not updated: #{inspect(why)}"
        )

        {:answer_failed, {:refused, reason}}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the event list of the button interaction " <>
            "#{interaction.id} was not updated crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, {:refused, reason}}
    end
  end

  # Each button says which page it shows by its action.
  @older EventList.older_action()
  @newer EventList.newer_action()
  @refresh EventList.refresh_action()

  defp which(@older, event_id), do: {:older_than, event_id}
  defp which(@newer, event_id), do: {:newer_than, event_id}
  defp which(@refresh, nil = _no_event), do: :first

  defp card_of(:first), do: :first
  defp card_of(_paged), do: :paged

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
