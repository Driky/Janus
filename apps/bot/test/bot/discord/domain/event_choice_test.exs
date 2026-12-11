defmodule Bot.Discord.Domain.EventChoiceTest do
  use ExUnit.Case, async: true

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
