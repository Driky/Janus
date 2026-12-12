defmodule Bot.Discord.Domain.AttendanceReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.AttendanceReply
  alias Bot.Discord.Domain.EventSchedule

  # Going is for a participant on the roster, and anyone joins it with
  # Interested, which the card offers beside Going.
  test "tells a member not on the roster to click Interested first" do
    expected = "You are not on this event's roster yet: click Interested first, then Going."

    assert AttendanceReply.not_on_roster() == expected
  end

  # Going is offered on a scheduled event only, but a card drawn before
  # can still be clicked, and the web app may ask early: the member learns
  # Going opens later, not that it never will.
  test "says an event not scheduled yet takes Going once its date is fixed" do
    expected = "This event's date is not fixed yet: Going opens once it is scheduled."

    assert AttendanceReply.not_scheduled() == expected
  end

  # Both attempts timing out may still have recorded Going, so the reply
  # cannot say it was not; a repeat confirmation records nothing more.
  test "says it could not confirm the attendance and that clicking Going again is safe" do
    expected = "Janus could not confirm your attendance. Clicking Going again is safe."

    assert AttendanceReply.not_confirmed() == expected
  end

  # A refusal (a wrong API token, a Person gone, a conflict this bot does
  # not know) does not pass with time, so the reply promises no retry.
  test "says it could not record the attendance and to ask whoever runs the bot" do
    expected =
      "Janus could not record your attendance. Ask whoever runs the bot to check its log."

    assert AttendanceReply.not_recorded() == expected
  end

  # A Going drawn for a date the event no longer has records nothing: the
  # member is given the date the event has now, in its zone and in
  # theirs, and sent to the buttons drawn for it. 19:00 in Paris is 18:00
  # UTC in December.
  test "says the date changed since the button was drawn, gives the date the event has now, and where to answer again" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180,
      tentative: false
    }

    expected =
      "The date changed since this button was drawn: the event is now on " <>
        "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris, which in your time zone is " <>
        "<t:1797098400:F> (<t:1797098400:R>). Nothing was recorded. If you can make it, " <>
        "click Going again on the latest request or on the status card; if not, click " <>
        "Can't make it there."

    assert AttendanceReply.date_changed(schedule) == expected
  end

  # The event could not be read once the server said the date changed:
  # the reply still says why nothing was recorded and where to answer.
  test "says the date changed since the button was drawn, and where to answer again, when the date the event has now is not known" do
    expected =
      "The date changed since this button was drawn. Nothing was recorded. The latest " <>
        "request and the status card show the new date: if you can make it, click Going " <>
        "again there; if not, click Can't make it there."

    assert AttendanceReply.date_changed(nil) == expected
  end
end
