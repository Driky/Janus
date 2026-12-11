defmodule Bot.Discord.Infrastructure.DeclareInterestButton do
  @moduledoc """
  The handler of the Interested button on an event's status card
  (`declare_interest:<event_id>`, see `Bot.Discord.Domain.StatusCard`). A
  click asks the server to declare the interest of the Person who
  clicked, which puts them on the event's roster, Interested. The status
  card is public, so the click is acknowledged with a deferred private
  reply (type 5, flag 64), which is then edited to say how it went (see
  `Bot.Discord.Domain.InterestReply`). The click never edits the status
  card: the server records `InterestDeclared`, then `RosterChanged`, from
  which the bot redraws it.

  The reply says the member is on the roster, Interested, whether this
  click put them there, took them back from Going, or they were already
  (the server answers each the same, and the one reply is true of all
  three); that the event is no longer
  available, when there is no event the Person may see; that it is not
  published yet, for a draft; that it no longer takes interest, for an
  event that took place, is settling up, done or cancelled; that Janus
  could not record their interest and to ask whoever runs the bot, when
  the server refused it in a way that does not pass with time; and
  otherwise, when the server could not be reached or failed, the Person
  could not be resolved or the bot crashed, which is logged without its
  arguments, that Janus could not confirm their interest and that clicking
  Interested again is safe.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.InterestReply
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case declared(interaction, ButtonId.event_id(button_id), person) do
      :ok ->
        edit_reply(interaction, InterestReply.interested(), :done)

      {:error, :not_found} ->
        edit_reply(interaction, InterestReply.no_longer_available(), {:refused, :not_found})

      {:error, :not_published} ->
        edit_reply(interaction, InterestReply.not_published(), {:refused, :not_published})

      {:error, :no_longer_open} ->
        edit_reply(
          interaction,
          InterestReply.no_longer_takes_interest(),
          {:refused, :no_longer_open}
        )

      {:error, :rejected} ->
        edit_reply(interaction, InterestReply.not_recorded(), {:refused, :rejected})

      {:error, reason} when reason in [:unavailable, :crashed] ->
        edit_reply(interaction, InterestReply.not_confirmed(), {:refused, reason})
    end
  end

  # Without the Person, no interest can be recorded for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: edit_reply(interaction, InterestReply.not_confirmed(), {:refused, :unavailable})

  def handle(interaction, _button_id, :error),
    do: edit_reply(interaction, InterestReply.not_confirmed(), {:refused, :crashed})

  # A crash of the declaration still gets the member an answer, and is
  # logged without the arguments its stack frames carry.
  defp declared(interaction, event_id, person) do
    server().declare_interest(event_id, person.person_id)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Declaring interest from the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp edit_reply(interaction, content, answer) do
    case DiscordCall.guarded(fn ->
           discord_api().edit_interaction_response(interaction, %{content: content})
         end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "after declaring interest: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} after declaring interest crashed, so whether Discord got it " <>
            "is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
