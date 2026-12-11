defmodule Bot.Discord.Infrastructure.SetDateButton do
  @moduledoc """
  The handler of the Set date button on a setup card
  (`set_date:<event_id>`, see `Bot.Discord.Domain.SetupCard`). A click is
  acknowledged with the Set date form itself (interaction response type 9,
  `Bot.Discord.Domain.DateForm`), tied to the event, since Discord opens a
  form only as an interaction's first answer, within its 3 seconds.

  The form is prefilled as `Bot.Discord.Domain.DateForm.prefill/2` says:
  with the event's tentative date, or, for an event with no date, as the
  Call for interest form is, with the zone the server suggests for the
  member. So the acknowledgement reads the event as a reader acting for no
  Person (`get_event_briefly`, an event gauging interest being published)
  and the server's defaults for the member (`new_event_defaults`), both at
  once and each with its short timeout, so together they stay within
  Discord's 3 seconds. Neither read has a side effect: they are not the
  resolution of the acting Person, which the interaction handling still
  does after the form is sent. Neither is a reason to keep the member from
  the form: a read that fails (the server client logs why) or crashes
  (logged here, without its arguments) leaves what it would prefill
  empty, and the server checks the submission
  (`Bot.Discord.Infrastructure.SetDateSubmission`) whatever the form
  held. The form is the click's whole answer: the click ends `:done`.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DraftEventModal

  require Logger

  # Longer than either read's own timeout, which the server client gives
  # up at: a read still running then is given up too.
  @read_wait_ms 2_000

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)

    defaults =
      read(interaction, "the server's defaults", fn -> suggested_zone(user_id, server_id) end)

    event = read(interaction, "the event", fn -> schedule(event_id) end)

    form =
      event_id
      |> DateForm.form(DateForm.prefill(awaited(event), awaited(defaults)))
      |> DraftEventModal.response()

    {:answered, form, :done}
  end

  # The event's schedule, nil for one with no date or one the server could
  # not give, which the server client logged.
  defp schedule(event_id) do
    case server().get_event_briefly(event_id) do
      {:ok, event} -> event.schedule
      {:error, _logged} -> nil
    end
  end

  # The zone the server suggests for the member, nil for none or when it
  # could not be read, which the server client logged.
  defp suggested_zone(user_id, server_id) do
    case server().new_event_defaults(user_id, server_id) do
      {:ok, %{time_zone: time_zone}} -> time_zone
      {:error, _logged} -> nil
    end
  end

  # A read runs in a task of its own, so both run at once; a crash is
  # caught in it, logged without the arguments its stack frames carry,
  # and reads as nothing, as a failed read does.
  defp read(interaction, what, fun) do
    Task.async(fn ->
      try do
        fun.()
      catch
        kind, reason ->
          crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

          Logger.warning(
            "Opened the Set date form of interaction #{interaction.id} without #{what}: " <>
              "reading it crashed: #{crash}"
          )

          nil
      end
    end)
  end

  defp awaited(task) do
    case Task.yield(task, @read_wait_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, value} -> value
      _not_in_time -> nil
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
