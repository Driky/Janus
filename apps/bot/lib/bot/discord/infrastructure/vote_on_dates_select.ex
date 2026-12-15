defmodule Bot.Discord.Infrastructure.VoteOnDatesSelect do
  @moduledoc """
  The handler of the multi-select dropdown on the Dates tab of the
  personal event view (`vote_on_dates:<event_id>`, see
  `Bot.Discord.Domain.DatesTab`), offered while the event's date poll
  takes votes. Its submission casts the member's ballot: yes for each
  date option selected, no for every other option the dropdown was drawn
  with, read from the message as Discord handed it back, none selected
  being no to every option, which counts as having voted. The server
  takes it for a participant on the roster while the poll is open, and
  replaces whole the ballot they cast before.

  The pick is acknowledged with an update of the tab (type 7) that draws
  it again as Discord handed it back
  (`Bot.Discord.Infrastructure.MessageAsReceived`): Discord keeps a
  selection shown, and sends nothing for the same one submitted again,
  until the message is edited. Once the vote is taken, the event and its
  poll are read again and the tab redrawn in place with the member's
  answers and the new tally (`Bot.Discord.Infrastructure.DatesTabDrawing`).
  Unlike the event list's dropdown, which answers apart from its message,
  this pick is answered by its own tab, as the story asks: the redraw is
  read after the vote, so it shows the vote or a later one. Of two picks
  submitted moments apart, the first's redraw can still reach Discord
  after the second's and show the earlier answers; the server holds the
  later ballot, and the tab's Refresh shows it.

  Every other answer is a private message beside the tab, which stays as
  it was drawn (`Bot.Discord.Domain.VoteReply`): no event the Person may
  see; a draft; an event that took place, is settling up, done or
  cancelled; no poll ever opened; the poll closed, with the date set, read
  again, once the event is scheduled; the member not on the roster, told
  to click Interested first; a dropdown drawn for a poll replaced since,
  told to open the Dates tab again; a server that refused for good; and
  otherwise, when the server could not be reached or failed, the Person
  could not be resolved or the bot crashed, logged without its
  arguments, that Janus could not confirm the vote and that voting again
  is safe. The call is made once, never tried again (see
  `Bot.Discord.Infrastructure.ServerClient`). A vote taken whose tab
  cannot be redrawn says so privately, and that Refresh shows it. No log
  line carries the options picked.
  """

  @behaviour Bot.Discord.Infrastructure.SelectHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.VoteReply
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DatesTabDrawing
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.MessageAsReceived

  require Logger

  # Discord's interaction response that updates the message a component
  # sits on.
  @update_message 7

  @impl Bot.Discord.Infrastructure.SelectHandler
  def acknowledgement(interaction, _button_id),
    do:
      {:answer_later, %{type: @update_message, data: MessageAsReceived.data(interaction.message)}}

  @impl Bot.Discord.Infrastructure.SelectHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(button_id)

    case voted(interaction, event_id, person) do
      :ok ->
        case DatesTabDrawing.edit(interaction, event_id, person) do
          {:ok, edit} ->
            edit_tab(interaction, edit, :done)

          # The vote is taken: the pick did what it was for, and the tab,
          # left as it was drawn, is out of date.
          {:error, _reason} ->
            say_privately(interaction, VoteReply.voted_tab_not_redrawn(), :done)
        end

      {:error, :poll_closed} ->
        say_privately(
          interaction,
          VoteReply.poll_closed(date_set(event_id, person)),
          {:refused, :poll_closed}
        )

      {:error, refusal}
      when refusal in [
             :not_found,
             :not_published,
             :no_longer_open,
             :no_poll,
             :not_on_roster,
             :poll_changed
           ] ->
        say_privately(interaction, refusal_reply(refusal), {:refused, refusal})

      {:error, :rejected} ->
        say_privately(interaction, VoteReply.not_recorded(), {:refused, :rejected})

      {:error, reason} when reason in [:unavailable, :crashed] ->
        say_privately(interaction, VoteReply.not_confirmed(), {:refused, reason})
    end
  end

  # Without the Person, no vote can be cast for them; the server client
  # and ActingPerson logged why. An unresolved Person is the server's
  # failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_privately(interaction, VoteReply.not_confirmed(), {:refused, :unavailable})

  def handle(interaction, _button_id, :error),
    do: say_privately(interaction, VoteReply.not_confirmed(), {:refused, :crashed})

  # A crash building the ballot or casting it still gets the member an
  # answer, and is logged without the arguments its stack frames carry.
  defp voted(interaction, event_id, person) do
    request = %{person_id: person.person_id, answers: ballot(interaction)}

    case server().vote_on_date_poll(event_id, request) do
      {:ok, _poll} -> :ok
      {:error, reason} -> {:error, reason}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("Voting from the dropdown interaction #{interaction.id} crashed: #{crash}")
      {:error, :crashed}
  end

  # Yes for each date option selected, no for every other option of the
  # dropdown as it was drawn. Discord sends only values the dropdown
  # carries; one it did not draw is sent as yes all the same, for the
  # server to refuse as no date option of its poll.
  defp ballot(interaction) do
    picked = interaction.data.values || []
    drawn = drawn_options(interaction.message.components, interaction.data.custom_id)

    for(option_id <- drawn, do: {option_id, if(option_id in picked, do: :yes, else: :no)}) ++
      for option_id <- picked, option_id not in drawn, do: {option_id, :yes}
  end

  defp drawn_options(rows, custom_id) do
    rows
    |> Enum.flat_map(&(Map.get(&1, :components) || []))
    |> Enum.find(%{options: []}, &(Map.get(&1, :custom_id) == custom_id))
    |> Map.get(:options)
    |> Kernel.||([])
    |> Enum.map(& &1.value)
  end

  # The date the event has, once it is scheduled, for the reply to say:
  # nil while it still picks a date, and `:unknown` when it cannot be
  # read, the server client having logged why.
  defp date_set(event_id, person) do
    case server().get_event(event_id, person.person_id) do
      {:ok, %Event{status: "scheduled", schedule: schedule}} when schedule != nil -> schedule
      {:ok, %Event{status: "picking_a_date"}} -> nil
      _other -> :unknown
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("Reading the date set after a refused vote crashed: #{crash}")
      :unknown
  end

  defp refusal_reply(:not_found), do: VoteReply.no_longer_available()
  defp refusal_reply(:not_published), do: VoteReply.not_published()
  defp refusal_reply(:no_longer_open), do: VoteReply.no_longer_open()
  defp refusal_reply(:no_poll), do: VoteReply.no_poll()
  defp refusal_reply(:not_on_roster), do: VoteReply.not_on_roster()
  defp refusal_reply(:poll_changed), do: VoteReply.poll_changed()

  # The tab stays as it was drawn: a private message beside it says why.
  defp say_privately(interaction, content, answer) do
    message = %{content: content, flags: 64}

    # Nostrum answers {:ok} when it does not wait for the created message.
    case DiscordCall.guarded(fn ->
           discord_api().create_followup_message(interaction, message)
         end) do
      {:ok} ->
        answer

      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not answer the vote from the dropdown interaction #{interaction.id} " <>
            "privately: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that answers the vote from the dropdown interaction " <>
            "#{interaction.id} privately crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  # The pick is a new interaction, so Discord lets the bot edit the tab
  # for 15 minutes from now, however old the tab is.
  defp edit_tab(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not redraw the dates tab after a vote from the dropdown interaction " <>
            "#{interaction.id}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the dates tab after a vote from the dropdown " <>
            "interaction #{interaction.id} crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
