defmodule Bot.Discord.Infrastructure.NewEventButton do
  @moduledoc """
  The handler of the New event button on the Start here post, and of the
  Try again button on the reply to a New event submission that drafted no
  event: it opens the form to draft an event
  (`Bot.Discord.Infrastructure.DraftEventModal`), under the custom ID
  `draft_event`. A refused Draft again submission's Try again is the Draft
  again button instead (`Bot.Discord.Infrastructure.DraftAgainButton`).

  Discord opens a form only as the click's first answer, within its 3
  seconds, so the acknowledgement is the form. It is prefilled with the
  time zone the server suggests for the member, read first with a short
  timeout, or left empty when the server suggests none or cannot be asked
  (the server client logs why, and this module a crash). That read
  registers nobody and has no side effect: it is not
  the resolution of the acting Person, which the interaction handling
  still does after the acknowledgement, leaving this handler nothing to do.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DraftEventModal

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, _button_id) do
    %{time_zone: suggested_time_zone(interaction)}
    |> DraftEventForm.form()
    |> DraftEventModal.response()
  end

  # A prefill is no reason to keep the member waiting or to fail the click:
  # on any failure the field is left empty, showing its example. The server
  # client logs a failed call; a crash is logged here, without the
  # arguments its stack frames carry.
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

  # The form is the answer: its submission is another interaction.
  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(_interaction, _button_id, _resolution), do: :ok

  defp server, do: Application.fetch_env!(:bot, :server)
end
