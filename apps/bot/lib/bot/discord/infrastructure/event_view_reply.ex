defmodule Bot.Discord.Infrastructure.EventViewReply do
  @moduledoc """
  Shows a Person their personal event view on its Overview tab
  (`Bot.Discord.Domain.OverviewTab`) by editing an interaction's deferred
  private reply, through the edit the tab's Refresh redraws it with
  (`Bot.Discord.Infrastructure.OverviewTabMessage`), so the tab carries
  its Refresh from the start. The Details button
  (`Bot.Discord.Infrastructure.OpenEventViewButton`) answers its click
  with it, `/event view` (`Bot.Discord.Infrastructure.EventCommand`) its
  command, and the event list's dropdown
  (`Bot.Discord.Infrastructure.OpenListedEventSelect`) its pick.

  The caller gives how the view is read for the resolved Person, and
  what the reply says when that read finds no event the Person may see,
  with the reason the interaction ends refused with. The reply says
  instead that the event could not be shown
  (`Bot.Discord.Domain.OverviewTab.not_shown/1`) when the server could
  not be reached or failed or the Person could not be resolved
  (`:unavailable`), the server refused (`:rejected`), or the bot crashed
  reading the view or drawing the tab (`:crashed`, logged without its
  arguments). A reply Discord refuses, or whose call crashes, is logged.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.OverviewTabMessage
  alias Nostrum.Struct.Interaction

  require Logger

  @typedoc """
  How the view is read for the resolved Person: the view, or why there is
  none to show.
  """
  @type read ::
          (Server.resolved_person() ->
             {:ok, PersonalEventView.t()} | {:error, Server.read_failure()})

  @typedoc """
  What the reply says when there is no event the Person may see, and the
  reason the interaction ends refused with.
  """
  @type not_found :: {content :: String.t(), reason :: InteractionOutcome.reason()}

  @doc """
  Edits the deferred private reply of `interaction`, named `subject` in
  the log lines (such as `button interaction <id>`), into the view `read`
  gives for the Person of `resolution`, and returns how it ended.
  """
  @spec show(Interaction.t(), String.t(), ActingPerson.resolution(), read(), not_found()) ::
          InteractionOutcome.work()
  def show(interaction, subject, {:resolved, _member, person}, read, {not_found, reason}) do
    case shown(subject, read, person) do
      {:ok, edit} ->
        edit_reply(interaction, subject, edit, :done)

      {:error, :not_found} ->
        edit_reply(interaction, subject, %{content: not_found}, {:refused, reason})

      {:error, failure} when failure in [:unavailable, :rejected, :crashed] ->
        say_not_shown(interaction, subject, failure)
    end
  end

  # Without the Person, there is no view to read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def show(interaction, subject, {:unresolved, _member}, _read, _not_found),
    do: say_not_shown(interaction, subject, :unavailable)

  def show(interaction, subject, :error, _read, _not_found),
    do: say_not_shown(interaction, subject, :crashed)

  # Reading the view and drawing its tab are the risky steps: a crash of
  # either still gets the member an answer, and is logged without the
  # arguments its stack frames carry.
  defp shown(subject, read, person) do
    with {:ok, view} <- read.(person),
         do: {:ok, view |> OverviewTab.card() |> OverviewTabMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("Showing the personal event view of the #{subject} crashed: #{crash}")
      {:error, :crashed}
  end

  defp say_not_shown(interaction, subject, reason),
    do:
      edit_reply(
        interaction,
        subject,
        %{content: OverviewTab.not_shown(reason)},
        {:refused, reason}
      )

  defp edit_reply(interaction, subject, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the #{subject} with the personal event view: " <>
            inspect(why)
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the #{subject} with the " <>
            "personal event view crashed, so whether Discord got it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
