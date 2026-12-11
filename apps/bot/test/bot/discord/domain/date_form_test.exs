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
end
