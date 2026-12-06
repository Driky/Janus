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

  # The server's time zone database may be newer than the bot's, and know
  # a zone the bot's does not: the card still shows when, in UTC, saying
  # so.
  test "writes when an event takes place in UTC when the bot does not know its zone" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Mars/Olympus_Mons",
      duration_minutes: 180
    }

    assert EventTime.local_span(schedule) == "Sat 12 Dec 2026, 18:00 to 21:00, UTC"
  end

  # Discord writes the markup in each viewer's own zone and language, the
  # second as a duration from now.
  test "marks the start up for Discord to show in each viewer's zone" do
    schedule = %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180
    }

    assert EventTime.start_for_viewer(schedule) == "<t:1797098400:F> (<t:1797098400:R>)"
  end

  for {minutes, expected} <- [
        {1, "1 minute"},
        {45, "45 minutes"},
        {60, "1 hour"},
        {150, "2 hours 30 minutes"},
        {1_440, "1 day"},
        {1_681, "1 day 4 hours 1 minute"},
        {43_200, "30 days"}
      ] do
    test "writes a duration of #{minutes} minutes as #{expected}" do
      assert EventTime.duration(unquote(minutes)) == unquote(expected)
    end
  end
end
