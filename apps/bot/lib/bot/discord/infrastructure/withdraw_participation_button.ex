defmodule Bot.Discord.Infrastructure.WithdrawParticipationButton do
  @moduledoc """
  The handler of the Withdraw button on the Overview tab of the personal
  event view (`withdraw:<event_id>`, see `Bot.Discord.Domain.OverviewTab`),
  which the tab offers to a viewer Interested or Going while the event is
  gauging interest, picking a date or scheduled. A click asks the server
  to withdraw the Person who clicked, which makes them Withdrawn, off the
  event's roster, with no confirmation step: the click withdraws. It then
  reads their view again (`Bot.Discord.Application.ReadPersonalEventView`)
  and redraws the tab in place, as Refresh does, now showing them
  Withdrawn, with no Withdraw: the click is acknowledged with a deferred
  update (type 6) of the message the button sits on. The click tells
  nobody else: the server records `ParticipantWithdrew`, from which the
  bot tells the organizers in the event's post, then `RosterChanged`,
  from which it redraws the status card.

  Every other answer is a private message beside the tab, which stays as
  it was, still true as of its last draw (see
  `Bot.Discord.Domain.WithdrawReply`): that the event is no longer
  available, when there is no event the Person may see; that it is not
  published yet, for a draft; that it took place or was cancelled, for an
  event that took place, is settling up, done or cancelled since the tab
  was drawn; that the member is not on the roster, for one who declined
  on the status card since; that Janus could not record it and to ask
  whoever runs the bot, when the server refused it in a way that does not
  pass with time; and otherwise, when the server could not be reached or
  failed, the Person could not be resolved or the bot crashed, which is
  logged without its arguments, that Janus could not withdraw them and
  that clicking Withdraw again is safe. The call is made once, never
  tried again (see `Bot.Discord.Infrastructure.ServerClient`). Once the
  server recorded the withdrawal, a view that cannot be read again, or a
  tab that cannot be drawn, leaves the tab as it was, now out of date,
  with a private message that the member withdrew and that Refresh shows
  where they stand. An edit or message Discord refuses, or whose call
  crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.WithdrawReply
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(button_id)

    case withdrawn(interaction, event_id, person) do
      :ok ->
        case redrawn(interaction, event_id, person) do
          {:ok, edit} ->
            edit_tab(interaction, edit, :done)

          # The withdrawal is recorded: the click did what it was for, and
          # the tab, left as it was, is out of date.
          {:error, _reason} ->
            say_privately(interaction, WithdrawReply.withdrawn_tab_not_redrawn(), :done)
        end

      {:error, refusal}
      when refusal in [:not_found, :not_published, :no_longer_open, :not_on_roster] ->
        say_privately(interaction, refusal_reply(refusal), {:refused, refusal})

      {:error, :unavailable} ->
        say_privately(interaction, WithdrawReply.not_confirmed(), {:refused, :unavailable})

      {:error, :rejected} ->
        say_privately(interaction, WithdrawReply.not_recorded(), {:refused, :rejected})

      {:error, :crashed} ->
        say_privately(interaction, WithdrawReply.not_confirmed(), {:refused, :crashed})
    end
  end

  # Without the Person, no withdrawal can be recorded for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_privately(interaction, WithdrawReply.not_confirmed(), {:refused, :unavailable})

  def handle(interaction, _button_id, :error),
    do: say_privately(interaction, WithdrawReply.not_confirmed(), {:refused, :crashed})

  # A crash of the withdrawal still gets the member an answer, and is
  # logged without the arguments its stack frames carry.
  defp withdrawn(interaction, event_id, person) do
    server().withdraw_participation(event_id, person.person_id)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("Withdrawing from the button interaction #{interaction.id} crashed: #{crash}")
      {:error, :crashed}
  end

  # Reading the view and drawing its tab are guarded as Refresh guards
  # them: the server client logged a failed read, and a crash is logged
  # here without its arguments.
  defp redrawn(interaction, event_id, person) do
    with {:ok, view} <- ReadPersonalEventView.run(server(), event_id, person),
         do: {:ok, view |> OverviewTab.card() |> OverviewTabMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Redrawing the overview tab after a withdrawal from the button interaction " <>
          "#{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp refusal_reply(:not_found), do: WithdrawReply.no_longer_available()
  defp refusal_reply(:not_published), do: WithdrawReply.not_published()
  defp refusal_reply(:no_longer_open), do: WithdrawReply.no_longer_open()
  defp refusal_reply(:not_on_roster), do: WithdrawReply.not_on_roster()

  # The tab stays as it was, still true as of its last draw: a private
  # message beside it says why. Editing the tab instead would drop the
  # view it shows for a refusal.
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
          "Could not answer the withdrawal from the button interaction #{interaction.id} " <>
            "privately: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that answers the withdrawal from the button interaction " <>
            "#{interaction.id} privately crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  # The click is a new interaction, so Discord lets the bot edit the tab
  # for 15 minutes from now, however old the tab is.
  defp edit_tab(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not redraw the overview tab after a withdrawal from the button interaction " <>
            "#{interaction.id}: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the overview tab after a withdrawal from the " <>
            "button interaction #{interaction.id} crashed, so whether Discord got it is " <>
            "unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
