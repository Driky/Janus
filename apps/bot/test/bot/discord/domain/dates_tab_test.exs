defmodule Bot.Discord.Domain.DatesTabTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.Event

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @saturday_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @sunday_id "0193f1a2-7b3c-7def-8123-456789abcd03"
  @monday_id "0193f1a2-7b3c-7def-8123-456789abcd04"

  # Paris is on UTC+2 in June. Each date option shows its tally, the if
  # needed part left out at 0, and the viewer's own answer; the one that
  # leads is marked.
  test "shows each date option with its tally and the viewer's answer, the deadline and the duration, with the dropdown prefilled with their yes answers, Overview and Refresh" do
    {:ok, vote_id} = ButtonId.new(DatesTab.vote_action(), @event_id)
    {:ok, overview_id} = ButtonId.new(DatesTab.overview_action(), @event_id)
    {:ok, refresh_id} = ButtonId.new(DatesTab.refresh_action(), @event_id)

    poll =
      poll(%{
        leader: {:clear_leader, @saturday_id},
        own_answers: %{@saturday_id => :yes, @sunday_id => :no, @monday_id => :if_needed}
      })

    expected_card = %{
      title: "Picnic by the lake",
      fields: [
        %{
          name: "Date options (Europe/Paris, then your time zone)",
          value:
            "Sat 12 Jun 2027, 18:00 · <t:1812816000:f> · 3 yes · 1 if needed · leads · you: yes\n" <>
              "Sun 13 Jun 2027, 18:00 · <t:1812902400:f> · 1 yes · you: no\n" <>
              "Mon 14 Jun 2027, 18:00 · <t:1812988800:f> · nobody yet · you: if needed"
        },
        %{
          name: "Vote by",
          value:
            "Wed 9 Jun 2027, 18:00, Europe/Paris\nIn your time zone: <t:1812556800:F> (<t:1812556800:R>)"
        },
        %{name: "Duration", value: "3 hours"},
        %{
          name: "Your vote",
          value:
            "You voted. Pick every date you can make in the list below, then close it, to change it."
        }
      ],
      footer: "Dates",
      picker: %{
        button_id: vote_id,
        placeholder: "Pick every date you can make",
        min_values: 0,
        max_values: 3,
        options: [
          %{
            label: "Sat 12 Jun 2027, 18:00",
            description: "Europe/Paris · 3 yes · 1 if needed",
            value: @saturday_id,
            default: true
          },
          %{
            label: "Sun 13 Jun 2027, 18:00",
            description: "Europe/Paris · 1 yes",
            value: @sunday_id,
            default: false
          },
          %{
            label: "Mon 14 Jun 2027, 18:00",
            description: "Europe/Paris · nobody yet",
            value: @monday_id,
            default: false
          }
        ]
      },
      controls: [
        %{label: "Overview", button_id: overview_id},
        %{label: "Refresh", button_id: refresh_id}
      ]
    }

    assert DatesTab.card(event("picking_a_date"), poll) == expected_card
  end

  test "says after the deadline of an open poll with auto-accept on that the leading date is chosen automatically then" do
    expected_field = %{
      name: "At the deadline",
      value:
        "The leading date is chosen automatically. On a tie, or if nobody is available, " <>
          "the organizers pick the date."
    }

    card = DatesTab.card(event("picking_a_date"), poll(%{auto_accept: true}))

    assert Enum.at(card.fields, 2) == expected_field
  end

  # A poll may still say it is open after the event moved on: nothing is
  # chosen from it any more.
  test "says nothing of auto-accept once the event no longer picks a date" do
    card = DatesTab.card(event("scheduled"), poll(%{auto_accept: true}))

    assert Enum.map(Enum.drop(card.fields, 1), & &1.name) ==
             ["Date poll", "Duration", "Your vote"]
  end

  # Posted messages keep their custom IDs: these actions never change.
  test "draws its dropdown and buttons with the custom IDs vote_on_dates:, show_overview_tab: and refresh_dates_tab:" do
    card = DatesTab.card(event("picking_a_date"), poll(%{}))

    assert Enum.map([card.picker | card.controls], &ButtonId.encode(&1.button_id)) == [
             "vote_on_dates:#{@event_id}",
             "show_overview_tab:#{@event_id}",
             "refresh_dates_tab:#{@event_id}"
           ]
  end

  test "says a viewer who has not voted yet how to, with nothing selected in the dropdown" do
    card = DatesTab.card(event("picking_a_date"), poll(%{}))

    assert {List.last(card.fields), Enum.map(card.picker.options, & &1.default)} ==
             {%{
                name: "Your vote",
                value:
                  "You have not voted yet. Pick every date you can make in the list below, then close it. Picking none says you can make none."
              }, [false, false, false]}
  end

  # Options equal on both counts are a tie, each marked.
  test "marks the tied date options" do
    card =
      DatesTab.card(event("picking_a_date"), poll(%{leader: {:tie, [@saturday_id, @sunday_id]}}))

    [options_field | _more] = card.fields

    assert options_field.value |> String.split("\n") |> Enum.map(&String.contains?(&1, "tied")) ==
             [true, true, false]
  end

  # A closed poll shows its final tally and the viewer's answers, with no
  # dropdown: the organizers pick the date.
  test "shows a closed poll's final tally and the viewer's answers, that the organizers pick the date, and no dropdown" do
    poll =
      poll(%{
        status: "closed",
        own_answers: %{@saturday_id => :yes, @sunday_id => :no, @monday_id => :no}
      })

    card = DatesTab.card(event("picking_a_date"), poll)

    assert {card.picker, Enum.drop(card.fields, 1)} ==
             {nil,
              [
                %{name: "Date poll", value: "Closed: the organizers pick the date."},
                %{name: "Duration", value: "3 hours"},
                %{name: "Your vote", value: "You voted."}
              ]}
  end

  # Once the date is set, picked or not from the poll, the poll takes no
  # vote, whatever it says.
  test "shows the poll of an event scheduled since as closed, its date set, with no dropdown" do
    card = DatesTab.card(event("scheduled"), poll(%{}))

    assert {card.picker, Enum.at(card.fields, 1), List.last(card.fields)} ==
             {nil,
              %{
                name: "Date poll",
                value: "Closed: the date is set. The Overview tab shows it."
              }, %{name: "Your vote", value: "You did not vote."}}
  end

  # A cancelled event goes on no date, whether one was set before the
  # cancel or not, and the poll may still say it is open.
  for status <- ["open", "closed"] do
    test "shows the poll of a cancelled event, #{status} when it was cancelled, as closed by the cancel, with no dropdown" do
      card = DatesTab.card(event("cancelled"), poll(%{status: unquote(status)}))

      assert {card.picker, Enum.at(card.fields, 1)} ==
               {nil, %{name: "Date poll", value: "Closed: the event is cancelled."}}
    end
  end

  test "says no date poll was opened for an event that has none, with Overview and Refresh" do
    card = DatesTab.card(event("gauging_interest"), nil)

    assert {card.fields, card.picker, Enum.map(card.controls, & &1.label)} ==
             {[%{name: "Date poll", value: "No date poll was opened for this event."}], nil,
              ["Overview", "Refresh"]}
  end

  defp event(status) do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: status,
      mode: "call_for_interest",
      schedule: nil
    }
  end

  defp poll(overrides) do
    struct!(
      %DatePoll{
        date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
        status: "open",
        deadline_at: ~U[2027-06-09 16:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        options: [
          %{
            option_id: @saturday_id,
            starts_at: ~U[2027-06-12 16:00:00Z],
            yes_count: 3,
            if_needed_count: 1
          },
          %{
            option_id: @sunday_id,
            starts_at: ~U[2027-06-13 16:00:00Z],
            yes_count: 1,
            if_needed_count: 0
          },
          %{
            option_id: @monday_id,
            starts_at: ~U[2027-06-14 16:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          }
        ]
      },
      overrides
    )
  end
end
