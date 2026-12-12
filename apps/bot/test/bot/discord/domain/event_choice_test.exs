defmodule Bot.Discord.Domain.EventChoiceTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.EventChoice
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventSchedule

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # A choice name renders no timestamp markup, so the date is written in
  # the event's own zone: 23:30 UTC on Friday is Saturday in Paris.
  test "names a scheduled event by its title and its start date in its own zone, and gives its event ID as the value" do
    entry =
      entry(%{
        title: "Board games",
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-11 23:30:00Z],
          ends_at: ~U[2026-12-12 02:30:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        }
      })

    expected_choice = %{name: "Board games · Sat 12 Dec 2026", value: @event_id}

    assert EventChoice.choice(entry) == expected_choice
  end

  # A call for interest's date may still move, as every card marks it.
  test "marks the date of a call for interest as tentative" do
    entry =
      entry(%{
        title: "Board games",
        mode: :call_for_interest,
        status: "gauging_interest",
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180,
          tentative: true
        }
      })

    expected_name = "Board games · Sat 12 Dec 2026 (tentative)"

    assert EventChoice.choice(entry).name == expected_name
  end

  # A newer server's time zone database may know a zone the bot's does
  # not: the date is then the UTC one, and says so, never posing as the
  # event's own.
  test "names the UTC date, saying so, for a time zone the bot does not know" do
    entry =
      entry(%{
        title: "Board games",
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-11 23:30:00Z],
          ends_at: ~U[2026-12-12 02:30:00Z],
          time_zone: "Mars/Olympus_Mons",
          duration_minutes: 180
        }
      })

    expected_name = "Board games · Fri 11 Dec 2026 UTC"

    assert EventChoice.choice(entry).name == expected_name
  end

  # A call for interest with no date yet, or a date poll still open.
  test "names an event with no start yet by its title and that it has no date" do
    entry = entry(%{title: "Board games", mode: :call_for_interest, status: "gauging_interest"})
    expected_name = "Board games · no date"

    assert EventChoice.choice(entry).name == expected_name
  end

  # The member is told which events are not the open ones people act on.
  for {status, words} <- [
        {"draft", "Draft"},
        {"took_place", "Took place"},
        {"settling_up", "Settling up"},
        {"done", "Done"},
        {"cancelled", "Cancelled"}
      ] do
    test "names an event whose status is #{status} with its status in words after its date" do
      entry = entry(%{title: "Board games", status: unquote(status)})
      expected_name = "Board games · no date · " <> unquote(words)

      assert EventChoice.choice(entry).name == expected_name
    end
  end

  for status <- ["gauging_interest", "picking_a_date"] do
    test "names an event whose status is #{status}, open to those who act on it, with no status" do
      entry = entry(%{title: "Board games", status: unquote(status)})
      expected_name = "Board games · no date"

      assert EventChoice.choice(entry).name == expected_name
    end
  end

  # Discord refuses a choice whose name is over 100 characters, counted
  # in code points, and the server caps a title at 100 graphemes, which
  # can be more: an accented letter written as a letter and a combining
  # accent is one grapheme and two characters. The title is cut on whole
  # graphemes, ending in an ellipsis, so its date and status still show.
  test "cuts a title too long for the 100 characters of a choice's name on whole graphemes, keeping its date and status" do
    accented = "e\u0301"
    title = String.duplicate(accented, 100)
    suffix = " · no date · Cancelled"
    kept_graphemes = div(100 - String.length(suffix) - 1, 2)
    expected_name = String.duplicate(accented, kept_graphemes) <> "…" <> suffix

    name = EventChoice.choice(entry(%{title: title, status: "cancelled"})).name

    assert name == expected_name
  end

  # Graphemes of one to four code points; the server trims a title, so it
  # starts with one that is no whitespace, and holds 1 to 100 graphemes.
  @graphemes ["a", " ", "é", "e\u0301", "👍🏽", "🇫🇷"]
  @statuses ["draft", "gauging_interest", "scheduled", "took_place", "settling_up", "cancelled"]

  # No date, a date in a zone the bot knows, and one in a zone it does
  # not, whose date says UTC, the longest.
  @schedules [
    nil,
    %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180
    },
    %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Mars/Olympus_Mons",
      duration_minutes: 180
    }
  ]

  property "names every event, whatever its mode and date, within the 1 to 100 characters Discord takes, its date and status kept whole" do
    check all first <- member_of(@graphemes -- [" "]),
              rest <- list_of(member_of(@graphemes), max_length: 99),
              status <- member_of(@statuses),
              mode <- member_of([:fixed_date, :call_for_interest]),
              schedule <- member_of(@schedules) do
      fields = %{status: status, mode: mode, schedule: schedule}
      entry = entry(Map.put(fields, :title, Enum.join([first | rest])))
      # With an empty title, the name is the date and status alone.
      date_and_status = EventChoice.choice(entry(Map.put(fields, :title, ""))).name

      name = EventChoice.choice(entry).name

      assert {DiscordText.character_count(name) in 1..100,
              String.ends_with?(name, date_and_status)} == {true, true}
    end
  end

  defp entry(fields) do
    struct!(
      %EventListEntry{
        event_id: @event_id,
        title: "Board games",
        status: "scheduled",
        mode: :fixed_date,
        schedule: nil,
        participation_status: nil
      },
      fields
    )
  end
end
