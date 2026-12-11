defmodule Bot.Discord.Infrastructure.NewEventForm do
  @moduledoc """
  The answers to a member who asks to draft a new event. The New event
  button (`Bot.Discord.Infrastructure.NewEventButton`) and `/event new`
  (`Bot.Discord.Infrastructure.EventCommand`) answer with the choice of
  its mode (`mode_choice/1`, see `Bot.Discord.Domain.ModeChoice`), and
  each button of the choice (`Bot.Discord.Infrastructure.ModeButton`)
  with the form of its mode (`acknowledgement/2`, see
  `Bot.Discord.Domain.DraftEventForm`, rendered by
  `Bot.Discord.Infrastructure.DraftEventModal`), its time zone prefilled
  with the one the server suggests for the member. In a Discord server the
  server says has no forum channel yet, where it drafts nothing, each
  answers instead with a private message saying a Discord server admin
  must run `/setup` first.

  Both read the server's defaults first, with a short timeout, since
  Discord takes an interaction's first answer within its 3 seconds. The
  choice reads them so a member is turned away before choosing, and the
  form reads them too, for its zone, and because a mode button is reached
  without the choice as well, from a Try again or an old message. When
  the server cannot be asked (the server client logs why, and this module
  a crash), the choice is answered and the form opens with its zone
  empty: the server still refuses the submission in a Discord server
  with no forum channel, and a slow read is no reason to turn a member
  away from one that has one. That read registers nobody and has no side
  effect: it is not the resolution of the acting Person, which the
  interaction handling still does after the answer is sent.
  """

  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.ModeChoice
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DraftEventModal
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.PrivateAnswer
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  The acknowledgement that answers a member acting in `interaction` who
  asks to draft a new event: the choice of its mode, privately, which
  ends the interaction `:done`; or, when the server says their Discord
  server has no forum channel, the private message that says so, which
  ends it refused (`:no_forum_channel`).
  """
  @spec mode_choice(Interaction.t()) :: InteractionHandling.acknowledgement()
  def mode_choice(interaction) do
    case defaults(interaction, "Answered interaction #{interaction.id} with the choice of mode") do
      %{forum_channel?: false} ->
        no_forum_channel()

      %{} ->
        answer = PrivateAnswer.response(ModeChoice.content(), ModeChoice.buttons())
        {:answered, answer, :done}
    end
  end

  @doc """
  The acknowledgement that answers the member acting in `interaction` who
  chose the mode `mode`: the form of that mode, prefilled with the time
  zone the server suggests for them, if any, which ends the interaction
  `:done`; or, when the server says their Discord server has no forum
  channel, the private message that says so, which ends it refused
  (`:no_forum_channel`).
  """
  @spec acknowledgement(Interaction.t(), DraftEventForm.mode()) ::
          InteractionHandling.acknowledgement()
  def acknowledgement(interaction, mode) do
    opened = "Opened the form of interaction #{interaction.id} with no time zone"

    case defaults(interaction, opened) do
      %{forum_channel?: false} ->
        no_forum_channel()

      %{time_zone: time_zone} ->
        form =
          mode
          |> DraftEventForm.form(%{time_zone: time_zone})
          |> DraftEventModal.response()

        {:answered, form, :done}
    end
  end

  defp no_forum_channel do
    answer = PrivateAnswer.response(DraftEventReply.no_forum_channel())
    {:answered, answer, {:refused, :no_forum_channel}}
  end

  # The defaults are no reason to keep the member waiting or to fail the
  # interaction: on any failure the answer goes on as if the Discord
  # server had a forum channel, and a form opens with its zone empty,
  # showing its example; the server still refuses a submission where there
  # is no forum channel. The server client logs a failed call; a crash is
  # logged here, after what was answered (`answered`), without the
  # arguments its stack frames carry.
  defp defaults(interaction, answered) do
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)

    case server().new_event_defaults(user_id, server_id) do
      {:ok, defaults} -> defaults
      {:error, _logged} -> %{time_zone: nil}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.warning(
        answered <>
          " and without checking that the Discord server has a forum channel: reading the " <>
          "defaults crashed: #{crash}"
      )

      %{time_zone: nil}
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
