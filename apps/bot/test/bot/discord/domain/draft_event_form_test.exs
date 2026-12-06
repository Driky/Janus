defmodule Bot.Discord.Domain.DraftEventFormTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DraftEventForm

  # Members type the start with a space, as people write it, or with the T
  # of ISO 8601; the server takes the T.
  for {typed, expected} <- [
        {"2027-03-14 19:30", "2027-03-14T19:30"},
        {"2027-03-14T19:30", "2027-03-14T19:30"},
        {"  2027-03-14 19:30 ", "2027-03-14T19:30"}
      ] do
    test "reads the start #{inspect(typed)} as #{expected}" do
      assert DraftEventForm.parse_start(unquote(typed)) == {:ok, unquote(expected)}
    end
  end

  # Only ISO's order: 03/04 is March 4 in some places and April 3 in
  # others. A day or time the calendar does not have is refused here too,
  # without asking the server.
  for typed <- [
        "14/03/2027 19:30",
        "2027-03-14",
        "2027-03-14 7:30",
        "2027-03-14 19:30:00",
        "2027-02-30 19:30",
        "2027-03-14 24:00",
        "2027-03-14 19:60",
        "tomorrow at 7",
        ""
      ] do
    test "refuses the start #{inspect(typed)}" do
      assert DraftEventForm.parse_start(unquote(typed)) == {:error, :invalid_start}
    end
  end

  for {typed, expected_minutes} <- [
        {"90m", 90},
        {"2h", 120},
        {"2h30", 150},
        {"2h30m", 150},
        {"1d", 1_440},
        {"1d4h", 1_680},
        {"1d 4h 30m", 1_710},
        {" 2H30M ", 150},
        {"1m", 1},
        {"30d", 43_200}
      ] do
    test "reads the duration #{inspect(typed)} as #{expected_minutes} minutes" do
      assert DraftEventForm.parse_duration(unquote(typed)) == {:ok, unquote(expected_minutes)}
    end
  end

  # A bare number could mean minutes or hours; the units say which. The
  # server takes 1 minute to 30 days.
  for typed <- ["", "90", "0m", "0h0m", "30d1m", "31d", "2 hours", "h", "1.5h", "2m30h", "-1h"] do
    test "refuses the duration #{inspect(typed)}" do
      assert DraftEventForm.parse_duration(unquote(typed)) == {:error, :invalid_duration}
    end
  end
end
