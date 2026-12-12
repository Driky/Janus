defmodule Bot.Discord.Infrastructure.SetDateButton do
  @moduledoc """
  The handler of the Set date button on a setup card
  (`set_date:<event_id>`, see `Bot.Discord.Domain.SetupCard`), and of the
  Reschedule button that takes its place on a scheduled event's
  (`reschedule:<event_id>`), which opens the Reschedule form, the same
  fields prefilled the same way, with the event's current date
  (`Bot.Discord.Domain.DateForm.reschedule_form/2`), its warnings naming
  that form. A click is acknowledged with the Set date form itself (interaction response type 9,
  `Bot.Discord.Domain.DateForm`), tied to the event, since Discord opens a
  form only as an interaction's first answer, within its 3 seconds.

  The form is prefilled as `Bot.Discord.Domain.DateForm.prefill/2` says:
  with the event's tentative date, or, for an event with no date, as the
  Call for interest form is, with the zone the server suggests for the
  member. So the acknowledgement reads the event as a reader acting for no
  Person (`get_event_briefly`, an event gauging interest being published)
  and the server's defaults for the member (`new_event_defaults`), both at
  once, each with its short timeout, and waited for together, one wait
  for both, so even reads that hang past their timeout keep the form
  within Discord's 3 seconds. Neither read has a side effect: they are not the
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
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DraftEventModal

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)
    reschedule? = ButtonId.action(button_id) == SetupCard.reschedule_action()
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)
    opened = %{interaction_id: interaction.id, title: title(reschedule?)}

    defaults =
      read(opened, "the server's defaults", fn -> suggested_zone(user_id, server_id) end)

    event = read(opened, "the event", fn -> schedule(event_id) end)

    [event_schedule, zone] = awaited([event, defaults])

    form =
      reschedule?
      |> form(event_id, DateForm.prefill(event_schedule, zone))
      |> DraftEventModal.response()

    {:answered, form, :done}
  end

  # The form the button opens: Set date's, or Reschedule's, which shares
  # its fields under its own action.
  defp form(true = _reschedule?, event_id, prefill),
    do: DateForm.reschedule_form(event_id, prefill)

  defp form(false = _reschedule?, event_id, prefill), do: DateForm.form(event_id, prefill)

  defp title(true = _reschedule?), do: "Reschedule"
  defp title(false = _reschedule?), do: "Set date"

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
  defp read(opened, what, fun) do
    Task.async(fn ->
      try do
        fun.()
      catch
        kind, reason ->
          crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

          Logger.warning(
            "Opened the #{opened.title} form of interaction #{opened.interaction_id} " <>
              "without #{what}: " <>
              "reading it crashed: #{crash}"
          )

          nil
      end
    end)
  end

  # The reads' values, in order, once each answered or one wait shared by
  # both is over (`:read_wait` under `:set_date_form` in
  # `config/config.exs`), longer than either read's own timeout, which the
  # server client gives up at: a read still running then is given up too,
  # and reads as nothing. The waiting is a port, `:yield_many` there,
  # `Task.yield_many/2` unless a test gives its own, called once with
  # both reads and the wait, which is what makes the wait shared.
  defp awaited(tasks) do
    form = Application.fetch_env!(:bot, :set_date_form)
    read_wait = Keyword.fetch!(form, :read_wait)
    yield_many = Keyword.get(form, :yield_many, &Task.yield_many/2)

    for {task, result} <- yield_many.(tasks, read_wait) do
      case result || Task.shutdown(task, :brutal_kill) do
        {:ok, value} -> value
        _not_in_time -> nil
      end
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
