defmodule Bot.Discord.Infrastructure.NewEventForm do
  @moduledoc """
  The answer to a member who asks for the New event form: the form to
  draft an event (`Bot.Discord.Domain.DraftEventForm`, rendered by
  `Bot.Discord.Infrastructure.DraftEventModal`) under the custom ID
  `draft_event`, its time zone prefilled with the one the server suggests
  for the member; or, in a Discord server the server says has no forum
  channel yet, where it drafts nothing, a private message saying a Discord
  server admin must run `/setup` first. The New event button
  (`Bot.Discord.Infrastructure.NewEventButton`) answers with it, and
  `/event new` (`Bot.Discord.Infrastructure.EventCommand`) with the same.

  Discord opens a form only as an interaction's first answer, within its 3
  seconds, so the server's defaults are read first, with a short timeout.
  When the server cannot be asked (the server client logs why, and this
  module a crash), the form opens with its zone empty: the server still
  refuses the submission in a Discord server with no forum channel, and a
  slow read is no reason to turn a member away from one that has one. That
  read registers nobody and has no side effect: it is not the resolution
  of the acting Person, which the interaction handling still does after
  the answer is sent.
  """

  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DraftEventModal
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.PrivateAnswer
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  The acknowledgement that answers the member acting in `interaction`: the
  New event form, prefilled with the time zone the server suggests for
  them, if any, which ends the interaction `:done`; or, when the server
  says their Discord server has no forum channel, the private message
  that says so, which ends it refused (`:no_forum_channel`).
  """
  @spec acknowledgement(Interaction.t(), DraftEventForm.mode()) ::
          InteractionHandling.acknowledgement()
  def acknowledgement(interaction, mode) do
    case defaults(interaction) do
      %{forum_channel?: false} ->
        answer = PrivateAnswer.response(DraftEventReply.no_forum_channel())
        {:answered, answer, {:refused, :no_forum_channel}}

      %{time_zone: time_zone} ->
        form =
          mode
          |> DraftEventForm.form(%{time_zone: time_zone})
          |> DraftEventModal.response()

        {:answered, form, :done}
    end
  end

  # The defaults are no reason to keep the member waiting or to fail the
  # interaction: on any failure the form opens with its zone empty,
  # showing its example, and the server still refuses the submission where
  # there is no forum channel. The server client logs a failed call; a
  # crash is logged here, without the arguments its stack frames carry.
  defp defaults(interaction) do
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)

    case server().new_event_defaults(user_id, server_id) do
      {:ok, defaults} -> defaults
      {:error, _logged} -> %{time_zone: nil}
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.warning(
        "Opened the form of interaction #{interaction.id} with no time zone and without " <>
          "checking that the Discord server has a forum channel: reading the defaults " <>
          "crashed: #{crash}"
      )

      %{time_zone: nil}
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
