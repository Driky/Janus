defmodule Bot.Discord.Domain.AttendanceReplyTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.AttendanceReply

  # Going is for a participant on the roster, and anyone joins it with
  # Interested, which the card offers beside Going.
  test "tells a member not on the roster to click Interested first" do
    expected = "You are not on this event's roster yet: click Interested first, then Going."

    assert AttendanceReply.not_on_roster() == expected
  end
end
