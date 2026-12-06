defmodule Bot.Discord.Infrastructure.NewEventButton do
  @moduledoc """
  The handler of the New event button on the Start here post, and of the
  Try again button on a reply for an event that was not drafted: it opens
  the form to draft an event (`Bot.Discord.Infrastructure.DraftEventModal`).

  Discord opens a form only as the click's first answer, within its 3
  seconds, so the acknowledgement is the form. It is prefilled with the
  time zone the server suggests for the member, read first with a short
  timeout. That read registers nobody and has no side effect: it is not
  the resolution of the acting Person, which the interaction handling
  still does after the acknowledgement, leaving this handler nothing to do.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.DraftEventModal

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, _button_id) do
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)
    {:ok, %{time_zone: time_zone}} = server().new_event_defaults(user_id, server_id)
    DraftEventModal.response(time_zone)
  end

  # The form is the answer: its submission is another interaction.
  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(_interaction, _button_id, _resolution), do: :ok

  defp server, do: Application.fetch_env!(:bot, :server)
end
