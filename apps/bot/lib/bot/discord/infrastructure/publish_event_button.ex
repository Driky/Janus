defmodule Bot.Discord.Infrastructure.PublishEventButton do
  @moduledoc """
  The handler of the Publish button on a draft's setup card
  (`publish_event:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A
  click asks the server to publish the event for the Person who clicked,
  which it does only for one of the event's organizers, whatever their
  role in its Discord server, then redraws the card in place from the
  event the server returned: the click is acknowledged with a deferred update
  (type 6) of the message the button sits on. The server records
  `EventPublished`, from which the bot creates the forum post.

  An event no longer a draft (a second click, or two clicks racing) is
  read again and its card redrawn, its whole post drawn first, recorded
  or not, as Refresh does (`Bot.Discord.Infrastructure.SetupCardEvent`);
  no event the Person may see turns the card into a line saying so; a
  read again that fails leaves the card as it was, with a private
  follow-up saying the event is already published and Refresh shows it.
  Otherwise the card stays as it was, still true, and a private follow-up
  says why the event was not published
  (`Bot.Discord.Domain.SetupCard.publish_failure/1`): the draft's start
  has passed, a tentative one included, with the Draft again button that
  opens the form of the draft's mode prefilled from it; the Discord
  server has no forum channel yet; the server failed or refused; the
  Person could not be resolved; or the bot crashed, which is logged
  without its arguments.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.SetupCardEvent
  alias Bot.Discord.Infrastructure.SetupCardMessage

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(button_id)

    case redrawn(interaction, event_id, person) do
      {:ok, edit} ->
        edit_card(interaction, edit, :done)

      {:error, reason}
      when reason in [
             :start_passed,
             :no_forum_channel,
             :already_published,
             :unavailable,
             :rejected,
             :crashed
           ] ->
        say_not_published(interaction, reason, event_id)

      # No event the Person may see: the card says so, with nothing left
      # to click.
      {:error, :not_found} ->
        edit_card(
          interaction,
          %{content: SetupCard.no_longer_available(), embeds: [], components: []},
          {:refused, :not_found}
        )
    end
  end

  # Without the Person, the event cannot be published for them; the
  # server client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, button_id, {:unresolved, _member}),
    do: say_not_published(interaction, :unavailable, ButtonId.event_id(button_id))

  def handle(interaction, button_id, :error),
    do: say_not_published(interaction, :crashed, ButtonId.event_id(button_id))

  # Publishing, reading the event and drawing its card are the risky
  # steps: a crash of any leaves the card as it was, with a private
  # notice, logged without the arguments its stack frames carry.
  defp redrawn(interaction, event_id, person) do
    with {:ok, event} <- published(event_id, person),
         do: {:ok, event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Publishing the event of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # The event as published, or, when it is no longer a draft (a second
  # click, or two clicks racing), as it is now, read for the Person, its
  # whole post drawn first, as Refresh does.
  defp published(event_id, person) do
    case server().publish_event(event_id, %{person_id: person.person_id}) do
      {:ok, event} -> {:ok, event}
      {:error, :not_a_draft} -> read_again(event_id, person)
      {:error, reason} -> {:error, reason}
    end
  end

  # The event is published already: a read that fails (the server client
  # logged why) leaves the card as it was, and the member is told it is
  # published, not that publishing failed.
  defp read_again(event_id, person) do
    case SetupCardEvent.read(event_id, person) do
      {:ok, event} -> {:ok, event}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _reason} -> {:error, :already_published}
    end
  end

  # The card stays as it was, still true; a private message beside it says
  # why the event was not published and what to do, with the button that
  # does it when there is one (Draft again, for a start that has passed).
  defp say_not_published(interaction, reason, event_id) do
    message =
      with_controls(
        %{content: SetupCard.publish_failure(reason), flags: 64},
        SetupCard.publish_failure_controls(reason, event_id)
      )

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
          "Could not say that the event of the button interaction #{interaction.id} " <>
            "was not published: #{inspect(why)}"
        )

        {:answer_failed, {:refused, reason}}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that says the event of the button interaction #{interaction.id} " <>
            "was not published crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, {:refused, reason}}
    end
  end

  defp with_controls(message, []), do: message

  defp with_controls(message, controls),
    do: Map.put(message, :components, ButtonRow.components(controls))

  defp edit_card(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not redraw the setup card of the button interaction #{interaction.id} " <>
            "after publishing: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that redraws the setup card of the button interaction " <>
            "#{interaction.id} after publishing crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
