defmodule Bot.Discord.Domain.DateFormTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Domain.EventSchedule

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # The date fields of the New event form, all required, since the date
  # is fixed for good, each prefilled with what it is given. The custom ID
  # ties the form to the event, and the router routes its action: this
  # pins it.
  test "is the form set_date:<event_id>, with the New event form's date fields, all required, prefilled" do
    {:ok, expected_form_id} = ButtonId.new("set_date", @event_id)
    prefill = %{start: "2026-12-12 19:00", duration_minutes: 150, time_zone: "Europe/Paris"}

    expected_form = %{
      form_id: expected_form_id,
      title: "Set date",
      fields: [
        %{
          id: "start",
          label: "Start (YYYY-MM-DD HH:MM, 24h)",
          style: :short,
          required?: true,
          min_length: 16,
          max_length: 20,
          placeholder: "2027-03-14 19:30",
          value: "2026-12-12 19:00"
        },
        %{
          id: "duration",
          label: "Duration (such as 2h30, 90m or 1d)",
          style: :short,
          required?: true,
          min_length: 2,
          max_length: 20,
          placeholder: "2h30",
          value: "2h30"
        },
        %{
          id: "time_zone",
          label: "Time zone (IANA, e.g. Europe/Paris)",
          style: :short,
          required?: true,
          min_length: 1,
          max_length: 64,
          placeholder: "Europe/Paris",
          value: "Europe/Paris"
        }
      ]
    }

    assert DateForm.form(@event_id, prefill) == expected_form
  end

  # Reschedule shares the Set date form's fields, all required, under its
  # own custom ID, which the router routes to the reschedule: this pins
  # it.
  test "is the form reschedule:<event_id>, titled Reschedule, with the Set date form's fields" do
    {:ok, expected_form_id} = ButtonId.new("reschedule", @event_id)
    prefill = %{start: "2026-12-12 19:00", duration_minutes: 150, time_zone: "Europe/Paris"}

    expected_form = %{
      DateForm.form(@event_id, prefill)
      | form_id: expected_form_id,
        title: "Reschedule"
    }

    assert DateForm.reschedule_form(@event_id, prefill) == expected_form
  end

  # The organizer sets for good what was their guess so far: the form
  # opens with the tentative date as they would type it, the start on the
  # wall clock of its own zone (19:00 in Paris is 18:00 UTC in December).
  test "prefills the form with the event's tentative date, its start on the wall clock of its zone" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 20:30:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 150,
      tentative: true
    }

    expected = %{start: "2026-12-12 19:00", duration_minutes: 150, time_zone: "Europe/Paris"}

    assert DateForm.prefill(schedule, "America/New_York") == expected
  end

  # An event with no tentative date opens the form as the Call for
  # interest form would: the zone the server suggests, the rest left to
  # type. A zone the bot's database does not know cannot give the start on
  # its wall clock: the start is left to type, never guessed in UTC.
  for {label, schedule, expected} <- [
        {"no date", nil, %{time_zone: "America/New_York"}},
        {"a date in a zone the bot does not know",
         %EventSchedule{
           starts_at: ~U[2026-12-12 18:00:00Z],
           ends_at: ~U[2026-12-12 20:30:00Z],
           time_zone: "Mars/Olympus",
           duration_minutes: 150,
           tentative: true
         }, %{duration_minutes: 150, time_zone: "Mars/Olympus"}}
      ] do
    test "prefills the form of an event with #{label} with what it can, the start left to type" do
      assert DateForm.prefill(unquote(Macro.escape(schedule)), "America/New_York") ==
               unquote(Macro.escape(expected))
    end
  end

  # The fields are read as the New event form's, by the same rules: the
  # start as the server takes it, the duration in minutes, the zone
  # trimmed; what keeps the bot from a schedule is said as there.
  for {label, submitted, expected} <- [
        {"a date into the schedule the server takes",
         %{"start" => "2027-07-03 19:30", "duration" => "4h", "time_zone" => " Europe/Lisbon "},
         {:ok,
          %{
            starts_at_local: "2027-07-03T19:30",
            duration_minutes: 240,
            time_zone: "Europe/Lisbon"
          }}},
        {"a start it cannot read as such",
         %{"start" => "3 July", "duration" => "4h", "time_zone" => "Europe/Lisbon"},
         {:error, :invalid_start}},
        {"a missing duration as such",
         %{"start" => "2027-07-03 19:30", "duration" => " ", "time_zone" => "Europe/Lisbon"},
         {:error, :missing_duration}}
      ] do
    test "reads #{label}" do
      assert DateForm.read(unquote(Macro.escape(submitted))) == unquote(Macro.escape(expected))
    end
  end

  # Each says why, privately, and what may fix it; Set date opens the form
  # again, since a form cannot be reopened from its refusal.
  for {reason, expected} <- [
        {:not_found, "Could not set the date: this event is no longer available to you."},
        {:not_an_organizer, "Could not set the date: only the event's organizers can set it."},
        {:not_published,
         "Could not set the date: the event is a draft. Publish it with its date, or draft " <>
           "it again with one."},
        {:already_scheduled,
         "Could not set the date: the event is scheduled already, its date fixed."},
        {:already_took_place, "Could not set the date: the event already took place."},
        {:already_cancelled, "Could not set the date: the event is cancelled."},
        {:invalid_start,
         "Could not set the date: write the start as YYYY-MM-DD HH:MM on a 24-hour clock, " <>
           "such as 2027-03-14 19:30, then click Set date again."},
        {:invalid_duration,
         "Could not set the date: write the duration in days, hours and minutes, such as " <>
           "2h30, 90m or 1d, from 1 minute to 30 days, then click Set date again."},
        {:missing_duration,
         "Could not set the date: a start needs a duration, such as 2h30, 90m or 1d. " <>
           "Click Set date again."},
        {:missing_time_zone,
         "Could not set the date: a start needs a time zone, an IANA name such as " <>
           "Europe/Paris. Click Set date again."},
        {:missing_duration_and_time_zone,
         "Could not set the date: a start needs a duration, such as 2h30, and a time zone, " <>
           "an IANA name such as Europe/Paris. Click Set date again."},
        {:unknown_time_zone,
         "Could not set the date: the server does not know that time zone. Use an IANA " <>
           "name, such as Europe/Paris or America/New_York, then click Set date again."},
        {{:refused_start, "the start is in the past"},
         "Could not set the date: the start is in the past. Click Set date again."},
        {:unavailable,
         "Could not set the date: the server could not be reached or failed. " <>
           "Try again in a moment."},
        {:rejected,
         "Could not set the date: the server refused. Ask whoever runs the bot, whose log " <>
           "says why."},
        {:crashed,
         "Could not set the date: something went wrong in the bot. Try again, and if it " <>
           "happens again, ask whoever runs the bot."}
      ] do
    test "says why the date was not set, for #{inspect(reason)}" do
      assert DateForm.failure(unquote(Macro.escape(reason))) == unquote(expected)
    end
  end

  # A Reschedule refused says so in its own words, and what the member
  # can put right says to click Reschedule again. An event whose date is
  # not set yet is told to use Set date.
  for {reason, expected} <- [
        {:not_found, "Could not reschedule: this event is no longer available to you."},
        {:not_an_organizer,
         "Could not reschedule: only the event's organizers can reschedule it."},
        {:not_published,
         "Could not reschedule: the event is a draft. Publish it with its date, or draft it " <>
           "again with one."},
        {:not_scheduled,
         "Could not reschedule: the event's date is not set yet. Refresh this card and click " <>
           "Set date to set it."},
        {:already_took_place, "Could not reschedule: the event already took place."},
        {:already_cancelled, "Could not reschedule: the event is cancelled."},
        {:invalid_start,
         "Could not reschedule: write the start as YYYY-MM-DD HH:MM on a 24-hour clock, " <>
           "such as 2027-03-14 19:30, then click Reschedule again."},
        {:invalid_duration,
         "Could not reschedule: write the duration in days, hours and minutes, such as " <>
           "2h30, 90m or 1d, from 1 minute to 30 days, then click Reschedule again."},
        {:missing_duration,
         "Could not reschedule: a start needs a duration, such as 2h30, 90m or 1d. " <>
           "Click Reschedule again."},
        {:missing_time_zone,
         "Could not reschedule: a start needs a time zone, an IANA name such as " <>
           "Europe/Paris. Click Reschedule again."},
        {:missing_duration_and_time_zone,
         "Could not reschedule: a start needs a duration, such as 2h30, and a time zone, " <>
           "an IANA name such as Europe/Paris. Click Reschedule again."},
        {:unknown_time_zone,
         "Could not reschedule: the server does not know that time zone. Use an IANA " <>
           "name, such as Europe/Paris or America/New_York, then click Reschedule again."},
        {{:refused_start, "the start is in the past"},
         "Could not reschedule: the start is in the past. Click Reschedule again."},
        {:unavailable,
         "Could not reschedule: the server could not be reached or failed. " <>
           "Try again in a moment."},
        {:rejected,
         "Could not reschedule: the server refused. Ask whoever runs the bot, whose log " <>
           "says why."},
        {:crashed,
         "Could not reschedule: something went wrong in the bot. Try again, and if it " <>
           "happens again, ask whoever runs the bot."}
      ] do
    test "says why the event was not rescheduled, for #{inspect(reason)}" do
      assert DateForm.reschedule_failure(unquote(Macro.escape(reason))) == unquote(expected)
    end
  end
end
