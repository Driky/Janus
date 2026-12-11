defmodule Bot.Discord.Domain.AttendanceReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.AttendanceReply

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
end
