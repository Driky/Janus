defmodule Bot.Discord.Infrastructure.NewEventForm do
  @moduledoc """
  The New event form as the interaction response that opens it: the form
  to draft an event (`Bot.Discord.Domain.DraftEventForm`, rendered by
  `Bot.Discord.Infrastructure.DraftEventModal`) under the custom ID
  `draft_event`, its time zone prefilled with the one the server suggests
  for the member. The New event button
  (`Bot.Discord.Infrastructure.NewEventButton`) opens it, and `/event new`
  (`Bot.Discord.Infrastructure.EventCommand`) opens the same.

  Discord opens a form only as an interaction's first answer, within its 3
  seconds, so the suggested zone is read first, with a short timeout, or
  left out when the server suggests none or cannot be asked (the server
  client logs why, and this module a crash). That read registers nobody
  and has no side effect: it is not the resolution of the acting Person,
  which the interaction handling still does after the form is sent.
  """

  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DraftEventModal
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  The response that opens the New event form for the member acting in
  `interaction`, prefilled with the time zone the server suggests for
  them, if any.
  """
  @spec response(Interaction.t()) :: %{
          type: 9,
          data: %{custom_id: String.t(), title: String.t(), components: [map()]}
        }
  def response(interaction) do
    %{time_zone: suggested_time_zone(interaction)}
    |> DraftEventForm.form()
    |> DraftEventModal.response()
  end

  # A prefill is no reason to keep the member waiting or to fail the
  # interaction: on any failure the field is left empty, showing its
  # example. The server client logs a failed call; a crash is logged here,
  # without the arguments its stack frames carry.
  defp suggested_time_zone(interaction) do
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)

    case server().new_event_defaults(user_id, server_id) do
      {:ok, %{time_zone: time_zone}} -> time_zone
      {:error, _logged} -> nil
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.warning(
        "Opened the form of interaction #{interaction.id} with no time zone: reading the " <>
          "suggested one crashed: #{crash}"
      )

      nil
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
