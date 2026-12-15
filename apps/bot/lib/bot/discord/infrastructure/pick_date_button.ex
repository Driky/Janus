defmodule Bot.Discord.Infrastructure.PickDateButton do
  @moduledoc """
  The handler of the Pick date button on the setup card of an event
  picking a date (`pick_date:<event_id>`, see
  `Bot.Discord.Domain.SetupCard`). Picking fixes the date for good, so a
  click picks nothing: it is acknowledged with a deferred private reply
  (type 5, flag 64), then reads the event and its date poll for the Person
  who clicked and edits the reply into what picking does and a dropdown of
  the poll's date options (`Bot.Discord.Domain.PickDateChoice`), a string
  select (component type 3) that takes one, whose pick sets the date
  (`Bot.Discord.Infrastructure.PickDateSelect`).

  The reply says instead why there is no dropdown
  (`Bot.Discord.Domain.PickDateReply.not_offered/1`), the interaction
  ending refused with the reason: there is nothing to pick from, as when
  the event moved on since its setup card was drawn or the start of every
  date option has passed; there is no event the Person may see
  (`:not_found`); the server could not be reached or failed, or the
  Person could not be resolved (`:unavailable`); the server refused
  (`:rejected`); or the bot crashed (`:crashed`, logged without its
  arguments). Clicking again is safe: the click only reads. A reply
  Discord refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.PickDateChoice
  alias Bot.Discord.Domain.PickDateReply
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @action_row 1
  @string_select 3

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case choice(interaction, ButtonId.event_id(button_id), person) do
      {:ok, edit} -> edit_reply(interaction, edit, :done)
      {:error, reason} -> say_not_offered(interaction, reason)
    end
  end

  # Without the Person, the event cannot be read for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_offered(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_offered(interaction, :crashed)

  # Reading the event and drawing the dropdown are the risky steps: a
  # crash of either still gets the member an answer, and is logged without
  # the arguments its stack frames carry.
  defp choice(interaction, event_id, person) do
    with {:ok, event} <- ReadEvent.run(server(), event_id, person),
         {:ok, message} <- PickDateChoice.message(event, DateTime.utc_now()) do
      {:ok, %{content: message.content, components: [dropdown(message.picker)]}}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Offering the date options of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp dropdown(picker) do
    %{
      type: @action_row,
      components: [
        %{
          type: @string_select,
          custom_id: ButtonId.encode(picker.button_id),
          placeholder: picker.placeholder,
          min_values: 1,
          max_values: 1,
          options: picker.options
        }
      ]
    }
  end

  defp say_not_offered(interaction, reason),
    do: edit_reply(interaction, %{content: PickDateReply.not_offered(reason)}, {:refused, reason})

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the private reply of the button interaction #{interaction.id} " <>
            "that offers the date options: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the private reply of the button interaction " <>
            "#{interaction.id} that offers the date options crashed, so whether Discord got " <>
            "it is unknown: " <> crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
