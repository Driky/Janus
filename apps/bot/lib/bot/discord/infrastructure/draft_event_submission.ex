defmodule Bot.Discord.Infrastructure.DraftEventSubmission do
  @moduledoc """
  The handler of a submitted form that drafts an event (see
  `Bot.Discord.Domain.DraftEventForm`): the New event form (action
  `draft_event`), which drafts a fixed date, the Call for interest form
  (`draft_call_for_interest`), and the form opened by Draft again, the
  New event form for a fixed date (`draft_again:<event_id>`) and the
  Call for interest form for a call for interest
  (`draft_again_call_for_interest:<event_id>`), each tied to the draft it
  is prefilled from. It acknowledges the submission with a private
  deferred reply, since drafting asks the server, then, once the
  interaction handling resolved the acting Person, drafts the event the
  form asks for, in the form's mode
  (`Bot.Discord.Application.DraftEvent`), under the idempotency key
  `discord-interaction:<the submission's interaction ID>`, and edits the
  reply into the event's setup card (`Bot.Discord.Domain.SetupCard`).
  A Draft again form's submission names the draft it is tied to, which
  the server gives the new draft the place of, since the form cannot
  carry it; a new event's form is tied to none and names none.

  Every form drafts a new event, with its own EventId, a draft drafted
  again from staying a draft. The Try again button on a failure reply
  (`Bot.Discord.Domain.DraftEventReply`) opens the form submitted again:
  the button of its mode for a new event's form, and for a Draft again
  form the Draft again button, which reads the draft again.
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  require Logger

  alias Bot.Discord.Application.DraftEvent
  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRow
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DiscordCall
  alias Bot.Discord.Infrastructure.SetupCardMessage

  # Drafting asks the server, which may take its timeout and a retry.
  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _modal_id),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, modal_id, {:resolved, member, person}),
    do: draft(interaction, modal_id, member, person)

  def handle(interaction, modal_id, {:unresolved, member}),
    do: draft(interaction, modal_id, member, nil)

  # Resolving crashed in the bot, which ActingPerson logged: there is no
  # member to draft for, and the member is told what a crash tells them.
  def handle(interaction, modal_id, :error),
    do: edit_reply(interaction, failed(modal_id, :crashed))

  defp draft(interaction, modal_id, member, person),
    do: edit_reply(interaction, drafted(interaction, modal_id, member, person))

  # Once the reply is deferred, Discord shows the bot thinking until it is
  # edited, so a crash of the drafting, or of drawing the card of the
  # drafted event, still ends in a reply. The two are caught apart: once
  # the server drafted the event, a crash drawing its card must not say it
  # was not drafted, nor offer a Try again that would draft a second one.
  # Each returns the edit and how it answers the member.
  defp drafted(interaction, modal_id, member, person) do
    case draft_event(interaction, modal_id, member, person) do
      {:ok, event} -> {card(interaction, event), :done}
      {:error, failure} -> failed(modal_id, failure)
    end
  end

  # A refused start carries the server's words, which stay out of the
  # outcome.
  defp failed(modal_id, failure),
    do: {failure_reply(modal_id, failure), {:refused, failure_reason(failure)}}

  defp failure_reason({:refused_start, _why}), do: :refused_start
  defp failure_reason(failure), do: failure

  defp draft_event(interaction, modal_id, member, person) do
    DraftEvent.run(server(), %{
      member: member,
      person: person,
      mode: DraftEventForm.mode(modal_id.action),
      submitted: submitted(interaction),
      idempotency_key: "discord-interaction:#{interaction.id}",
      drafted_again_from: ButtonId.event_id(modal_id)
    })
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Drafting the event of the form submission #{interaction.id} crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp card(interaction, event) do
    event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Drawing the setup card of event #{event.event_id}, drafted from the form " <>
          "submission #{interaction.id}, crashed: #{crash}"
      )

      %{content: DraftEventReply.card_not_shown(), embeds: [], components: []}
  end

  defp edit_reply(interaction, {edit, answer}) do
    case DiscordCall.guarded(fn -> discord_api().edit_interaction_response(interaction, edit) end) do
      {:ok, _message} ->
        answer

      {:error, reason} ->
        Logger.error(
          "Could not edit the reply to the form submission #{interaction.id}: " <>
            inspect(reason)
        )

        {:answer_failed, answer}

      {:crashed, crash} ->
        Logger.error(
          "The call to Discord that edits the reply to the form submission #{interaction.id} " <>
            "crashed, so whether Discord got it is unknown: #{crash}"
        )

        {:answer_unknown, answer}
    end
  end

  # A failure replaces the reply's whole content, so no card of an earlier
  # edit stays behind. Its Try again opens the form submitted again.
  defp failure_reply(modal_id, failure) do
    %{
      content: DraftEventReply.failure(failure),
      embeds: [],
      components: ButtonRow.components(DraftEventReply.controls(modal_id))
    }
  end

  # What the member typed, by each text input's custom ID: Discord hands a
  # form back as action rows of one text input each.
  defp submitted(interaction) do
    for row <- interaction.data.components || [],
        input <- row.components || [],
        into: %{},
        do: {input.custom_id, input.value || ""}
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
