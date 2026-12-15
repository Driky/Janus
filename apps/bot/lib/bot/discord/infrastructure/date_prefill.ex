defmodule Bot.Discord.Infrastructure.DatePrefill do
  @moduledoc """
  Reads what a form opened from a setup card's button is prefilled with
  when it takes the event's date: the Set date and Reschedule forms
  (`Bot.Discord.Infrastructure.SetDateButton`) and the Open date poll
  form (`Bot.Discord.Infrastructure.OpenDatePollButton`).

  The form is prefilled as `Bot.Discord.Domain.DateForm.prefill/2` says:
  with the event's date, or, for an event with no date, as the Call for
  interest form is, with the zone the server suggests for the member. So
  it reads the event as a reader acting for no Person
  (`get_event_briefly`, an event gauging interest being published) and
  the server's defaults for the member (`new_event_defaults`). The Open
  date poll form is prefilled from the event's closed date poll first
  (`Bot.Discord.Domain.DatePollForm.prefill/3`), so it reads the event's
  current date poll too (`get_date_poll_briefly`), an event on which none
  was ever opened having none to give.

  The reads run at once, each with its short timeout, and are waited for
  together, one wait for all, so even reads that hang past their timeout
  keep the form within Discord's 3 seconds. No read has a side effect:
  they are not the resolution of the acting Person, which the interaction
  handling still does after the form is sent. None is a reason to keep
  the member from the form: a read that fails (the server client logs
  why) or crashes (logged here, without its arguments) leaves what it
  would prefill empty, the time zone of a date poll that could not be read
  included, and the server checks the submission whatever the
  form held.
  """

  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Nostrum.Struct.Interaction

  require Logger

  @doc """
  What the form titled `title`, which the click `interaction` opens on
  the event `event_id`, is prefilled with.
  """
  @spec read(Interaction.t(), String.t(), String.t()) :: DateForm.prefill()
  def read(interaction, event_id, title) do
    opened = %{interaction_id: interaction.id, title: title}

    [schedule, zone] = awaited(date_reads(opened, interaction, event_id))

    DateForm.prefill(schedule, zone)
  end

  @doc """
  What the Open date poll form, which the click `interaction` opens on the
  event `event_id`, is prefilled with.
  """
  @spec read_for_date_poll(Interaction.t(), String.t()) :: DateForm.prefill()
  def read_for_date_poll(interaction, event_id) do
    opened = %{interaction_id: interaction.id, title: "Open date poll"}
    poll = started(opened, "the event's date poll", fn -> current_poll(event_id) end)

    [poll, schedule, zone] = awaited([poll | date_reads(opened, interaction, event_id)])

    DatePollForm.prefill(poll || :unknown, schedule, zone)
  end

  # The reads every form takes: the event's schedule, then the zone
  # suggested.
  defp date_reads(opened, interaction, event_id) do
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)

    [
      started(opened, "the event", fn -> schedule(event_id) end),
      started(opened, "the server's defaults", fn -> suggested_zone(user_id, server_id) end)
    ]
  end

  # The event's current date poll, `:no_poll` for an event with none, nil
  # for one the server could not give, which the server client logged.
  defp current_poll(event_id) do
    case server().get_date_poll_briefly(event_id) do
      {:ok, poll} -> poll
      {:error, :no_poll} -> :no_poll
      {:error, _logged} -> nil
    end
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

  # A read runs in a task of its own, so they all run at once; a crash is
  # caught in it, logged without the arguments its stack frames carry,
  # and reads as nothing, as a failed read does.
  defp started(opened, what, fun) do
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
  # all is over (`:read_wait` under `:set_date_form` in
  # `config/config.exs`), longer than any read's own timeout, which the
  # server client gives up at: a read still running then is given up too,
  # and reads as nothing. The waiting is a port, `:yield_many` there,
  # `Task.yield_many/2` unless a test gives its own, called once with
  # all the reads and the wait, which is what makes the wait shared.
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
