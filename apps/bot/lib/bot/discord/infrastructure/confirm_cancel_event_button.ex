defmodule Bot.Discord.Infrastructure.ConfirmCancelEventButton do
  @moduledoc """
  The handler of Yes, cancel it on the confirmation that the Cancel event
  button opens (`confirm_cancel_event:<event_id>`, see
  `Bot.Discord.Domain.SetupCard.cancel_confirmation/1`). A click asks the
  server to cancel the event for the Person who clicked, which it does
  only for one of the event's organizers, whatever their role in its
  Discord server, and is acknowledged with a deferred update (type 6) of
  the private confirmation it sits on. The confirmation then becomes a
  line saying the event is cancelled, with no button left
  (`Bot.Discord.Domain.SetupCard.cancelled/1`). The server records
  `EventCancelled`, from which the bot draws the forum post
  (`Bot.Discord.Infrastructure.EventCancelledHandler`); the setup card
  shows it once refreshed.

  It also answers Yes, cancel it on a draft's confirmation
  (`confirm_cancel_draft:<event_id>`), whose cancel was consented to for a
  private draft only: the request carries `only_while_draft: true`, so the
  server cancels the event only while it is still a draft. Once it was
  published since (`:no_longer_a_draft`), nothing is cancelled, and the
  confirmation turns into the one for the event read again for the
  Person, led by a line saying it was published since
  (`Bot.Discord.Domain.SetupCard.published_since_confirmation/1`), so the
  organizer consents to the public cancel or not; no event the Person may
  see says it is no longer available; a read that fails, or a crash
  reading the event or drawing the confirmation, logged without its
  arguments, leaves that line and says the setup card's Cancel event asks
  again (`Bot.Discord.Domain.SetupCard.published_since/0`), with no
  button. A draft-only cancel answered with an event that has a forum
  post, published then cancelled by another click or organizer before
  this click, says this click cancelled nothing and the event was
  cancelled already (`Bot.Discord.Domain.SetupCard.cancelled_already/0`).

  The confirmation says instead, with no button left, that the event is
  no longer available when there is no event the Person may see, and why
  it was not cancelled (`Bot.Discord.Domain.SetupCard.cancel_failure/1`)
  when the Person is not one of its organizers, the event already took
  place, the server could not be reached or failed or the Person could
  not be resolved (`:unavailable`), the server refused (`:rejected`), or
  the bot crashed cancelling or drawing the answer (`:crashed`, logged
  without its arguments). The Cancel event button on the setup card asks
  again. Clicking twice is safe: the server cancels an event once, and
  answers a second cancel with the event as it is. An edit Discord
  refuses, or whose call crashes, is logged.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.ReadEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    case cancelled(interaction, button_id, person) do
      {:ok, edit} ->
        edit_reply(interaction, edit, :done)

      # A draft the Person no longer organizes, or an event gone.
      {:error, :not_found} ->
        edit_reply(
          interaction,
          %{content: SetupCard.no_longer_available(), components: []},
          {:refused, :not_found}
        )

      {:error, :already_cancelled} ->
        edit_reply(
          interaction,
          %{content: SetupCard.cancelled_already(), components: []},
          {:refused, :already_cancelled}
        )

      # Yes on a draft's confirmation, once the draft was published: the
      # organizer is asked again, for the public cancel.
      {:error, :no_longer_a_draft} ->
        ask_again(interaction, ButtonId.event_id(button_id), person)

      {:error, reason}
      when reason in [:not_an_organizer, :already_took_place, :unavailable, :rejected, :crashed] ->
        say_not_cancelled(interaction, reason)
    end
  end

  # Without the Person, the event cannot be cancelled for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: say_not_cancelled(interaction, :unavailable)

  def handle(interaction, _button_id, :error), do: say_not_cancelled(interaction, :crashed)

  # Cancelling and drawing the line that says so are the risky steps: a
  # crash of either still gets the member an answer, and is logged
  # without the arguments its stack frames carry.
  defp cancelled(interaction, button_id, person) do
    with {:ok, event} <-
           server().cancel_event(ButtonId.event_id(button_id), cancel_request(button_id, person)),
         :ok <- cancelled_by_this_click(button_id, event),
         do: {:ok, %{content: SetupCard.cancelled(event), components: []}}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Cancelling the event of the button interaction #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # Nothing was cancelled whatever the read answers; without the event,
  # the setup card's Cancel event asks again. Reading the event and
  # drawing the confirmation are the risky steps: a crash of either is
  # logged without its arguments and answered as a failed read. The
  # server client logs a failed read.
  defp ask_again(interaction, event_id, person) do
    {edit, answer} = asked_again(interaction, event_id, person)
    edit_reply(interaction, edit, answer)
  end

  defp asked_again(interaction, event_id, person) do
    case ReadEvent.run(server(), event_id, person) do
      {:ok, event} ->
        confirmation = SetupCard.published_since_confirmation(event)

        {%{
           content: confirmation.content,
           components: ButtonRow.components(confirmation.controls)
         }, {:refused, :no_longer_a_draft}}

      # No event the Person may see any more: nothing is left to ask about.
      {:error, :not_found} ->
        {%{content: SetupCard.no_longer_available(), components: []}, {:refused, :not_found}}

      {:error, _reason} ->
        not_asked_again()
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Asking again to confirm the cancel of the button interaction #{interaction.id}, " <>
          "whose draft was published since, crashed: #{crash}"
      )

      not_asked_again()
  end

  defp not_asked_again,
    do: {%{content: SetupCard.published_since(), components: []}, {:refused, :no_longer_a_draft}}

  # The server cancels a draft-only cancel only while the event is a
  # draft, so one answered with a published event, which has its forum
  # post, found it cancelled already: it was published, then cancelled by
  # another click or organizer, before this click, which cancelled
  # nothing.
  defp cancelled_by_this_click(button_id, %Event{forum_post: forum_post}) do
    if draft_only?(button_id) and forum_post != nil,
      do: {:error, :already_cancelled},
      else: :ok
  end

  defp draft_only?(button_id),
    do: ButtonId.action(button_id) == SetupCard.confirm_cancel_draft_action()

  # Yes on a draft's confirmation was consented to for a private draft
  # only, so the server cancels it only while it still is one.
  defp cancel_request(button_id, person) do
    if draft_only?(button_id),
      do: %{person_id: person.person_id, only_while_draft: true},
      else: %{person_id: person.person_id}
  end

  defp say_not_cancelled(interaction, reason),
    do:
      edit_reply(
        interaction,
        %{content: SetupCard.cancel_failure(reason), components: []},
        {:refused, reason}
      )

  defp edit_reply(interaction, edit, answer) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, why} ->
        Logger.error(
          "Could not edit the confirmation of the button interaction #{interaction.id} " <>
            "after asking to cancel: #{inspect(why)}"
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the confirmation of the button interaction " <>
            "#{interaction.id} after asking to cancel crashed, so whether Discord got it is unknown: " <>
            crash
        )

        {:answer_unknown, answer}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
