defmodule Bot.Discord.Infrastructure.SetDateButton do
  @moduledoc """
  The handler of the Set date button on a setup card
  (`set_date:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A click is
  acknowledged with the Set date form itself (interaction response type 9,
  `Bot.Discord.Domain.DateForm`), tied to the event, since Discord opens a
  form only as an interaction's first answer, prefilled with the event's
  tentative date (`Bot.Discord.Domain.DateForm.prefill/2`). The server
  checks the submission (`Bot.Discord.Infrastructure.SetDateSubmission`).
  The form is the click's whole answer: the Person is still resolved, and
  the click ends there.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.DraftEventModal

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)
    defaults = Task.async(fn -> server().new_event_defaults(user_id, server_id) end)
    {:ok, event} = server().get_event_briefly(event_id)
    {:ok, %{time_zone: time_zone}} = Task.await(defaults)

    form =
      event_id
      |> DateForm.form(DateForm.prefill(event.schedule, time_zone))
      |> DraftEventModal.response()

    {:answered, form, :done}
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
