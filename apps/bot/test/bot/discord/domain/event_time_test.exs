defmodule Bot.Discord.Domain.EventTimeTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

  # Paris is on UTC+1 in December.
  test "writes when an event takes place in its zone, compactly" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180
    }

    assert EventTime.local_span(schedule) == "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris"
  end

  test "writes the end's day too when the event ends on another day in its zone" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-13 01:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 420
    }

    assert EventTime.local_span(schedule) ==
             "Sat 12 Dec 2026, 19:00 to Sun 13 Dec 2026, 02:00, Europe/Paris"
  end
end
