defmodule Bot.Discord.Domain.ConfirmRequestTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.EventSchedule

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 7
  # 19:00 in Paris is 18:00 UTC in December.
  @schedule %EventSchedule{
    starts_at: ~U[2026-12-12 18:00:00Z],
    ends_at: ~U[2026-12-12 21:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    tentative: false
  }

  # A milestone reply in the event post: it says the date is set, gives it
  # as the status card does, mentions those it asks, resolving their
  # mentions alone, and offers the status card's Going and Can't make it,
  # whose custom IDs the existing handlers answer. Its footer marks it as
  # the request of this Event version, so a replay finds it.
  test "asks those it names to confirm in one message, giving the date as the status card does" do
    user_ids = ["80351110224678913", "80351110224678914"]
    {:ok, going} = ButtonId.new("confirm_attendance", @event_id)
    {:ok, cant_make_it} = ButtonId.new("decline_participation", @event_id)

    expected = [
      %{
        content:
          "The date is set. Are you coming? Click Going, or Can't make it.\n" <>
            "<@80351110224678913> <@80351110224678914>",
        mentions: user_ids,
        embed: %{
          title: "The date is set",
          fields: [
            %{
              name: "When",
              value:
                "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris\n" <>
                  "In your time zone: <t:1797098400:F> (<t:1797098400:R>)"
            },
            %{name: "Duration", value: "3 hours"}
          ],
          footer: "Confirm request, Event version 7"
        },
        buttons: [
          %{label: "Going", button_id: going},
          %{label: "Can't make it", button_id: cant_make_it}
        ]
      }
    ]

    assert ConfirmRequest.messages(@event_id, @schedule, @event_version, user_ids) == expected
  end
end
