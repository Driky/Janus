defmodule Bot.Discord.Infrastructure.DraftEventSubmission do
  @moduledoc """
  The handler of a submitted New event form (action `draft_event`, see
  `Bot.Discord.Domain.DraftEventForm`): it acknowledges the submission with
  a private deferred reply, since drafting asks the server, then, once the
  interaction handling resolved the acting Person, drafts the event the
  form asks for (`Bot.Discord.Application.DraftEvent`) under the
  idempotency key `discord-interaction:<the submission's interaction ID>`,
  and edits the reply into the event's setup card
  (`Bot.Discord.Domain.SetupCard`).
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  require Logger

  alias Bot.Discord.Application.DraftEvent
  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.SetupCardMessage

  # Drafting asks the server, which may take its timeout and a retry.
  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _modal_id), do: CommandHandler.deferred_private_response()

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, _modal_id, {:resolved, member, person}),
    do: draft(interaction, member, person)

  def handle(interaction, _modal_id, {:unresolved, member}),
    do: draft(interaction, member, nil)

  # Resolving crashed in the bot, which ActingPerson logged: there is no
  # member to draft for, and the member is told what a crash tells them.
  def handle(interaction, _modal_id, :error),
    do: edit_reply(interaction, reply({:error, :crashed}))

  defp draft(interaction, member, person),
    do: edit_reply(interaction, drafted(interaction, member, person))

  # Once the reply is deferred, Discord shows the bot thinking until it is
  # edited, so a crash of the drafting, or of drawing the card of the
  # drafted event, still ends in a reply.
  defp drafted(interaction, member, person) do
    server()
    |> DraftEvent.run(%{
      member: member,
      person: person,
      submitted: submitted(interaction),
      idempotency_key: "discord-interaction:#{interaction.id}"
    })
    |> reply()
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Drafting the event of the form submission #{interaction.id} crashed: #{crash}"
      )

      reply({:error, :crashed})
  end

  defp edit_reply(interaction, edit) do
    case discord_api().edit_interaction_response(interaction, edit) do
      {:ok, _message} ->
        :ok

      {:error, reason} ->
        Logger.error(
          "Could not edit the reply to the form submission #{interaction.id}: " <>
            inspect(reason)
        )
    end
  end

  defp reply({:ok, event}), do: event |> SetupCard.card() |> SetupCardMessage.edit()

  # A failure replaces the reply's whole content, so no card of an earlier
  # edit stays behind.
  defp reply({:error, failure}) do
    %{
      content: DraftEventReply.failure(failure),
      embeds: [],
      components: SetupCardMessage.components(DraftEventReply.controls())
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
