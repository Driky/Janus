defmodule Bot.Discord.Domain.PickDateChoiceTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PickDateChoice

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @saturday_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @sunday_id "0193f1a2-7b3c-7def-8123-456789abcd03"
  @monday_id "0193f1a2-7b3c-7def-8123-456789abcd04"
  @saturday ~U[2099-06-13 16:00:00Z]
  @before_all ~U[2099-06-01 00:00:00Z]

  # 18:00 in Paris is 16:00 UTC in June. Every date option is offered,
  # whatever its tally: the organizers decide. The custom IDs already
  # posted keep their action, so this pins it.
  test "lists each date option with its start in the poll's zone and its tally, under pick_date_option:<event_id>" do
    expected_options = [
      %{
        label: "Sat 13 Jun 2099, 18:00",
        description: "Europe/Paris · 3 yes · 1 if needed · leads",
        value: @saturday_id
      },
      %{
        label: "Sun 14 Jun 2099, 18:00",
        description: "Europe/Paris · 1 yes",
        value: @sunday_id
      },
      %{
        label: "Mon 15 Jun 2099, 18:00",
        description: "Europe/Paris · nobody yet",
        value: @monday_id
      }
    ]

    {:ok, %{picker: picker}} = PickDateChoice.message(event(), @before_all)

    assert {ButtonId.encode(picker.button_id), picker.options} ==
             {"pick_date_option:#{@event_id}", expected_options}
  end

  # Message content is markdown, so the title shows as typed. What a pick
  # does cannot be undone, and closes the poll when it is still open.
  for {status, expected_consequence} <- [
        {"open", "It is set for good, the date poll closes, and everyone Interested"},
        {"closed", "It is set for good, and everyone Interested"}
      ] do
    test "says what a pick from a poll that is #{status} does, naming the event as typed" do
      expected_content =
        "Pick the date of Picnic \\*by\\* the lake. #{unquote(expected_consequence)} is asked " <>
          "to confirm they come."

      event = event(%{title: "Picnic *by* the lake", date_poll: poll(unquote(status))})

      {:ok, %{content: content}} = PickDateChoice.message(event, @before_all)

      assert content == expected_content
    end
  end

  # The server's rule: a start before the current instant has passed, one
  # at it has not.
  for {title, now, expected_ids, says_left_out?} <- [
        {"keeps a date option starting right now", @saturday,
         [@saturday_id, @sunday_id, @monday_id], false},
        {"leaves out a date option whose start has passed, saying so",
         DateTime.add(@saturday, 1, :second), [@sunday_id, @monday_id], true}
      ] do
    test title do
      now = unquote(Macro.escape(now))

      {:ok, message} = PickDateChoice.message(event(), now)

      assert {Enum.map(message.picker.options, & &1.value),
              message.content =~ "The date options whose start has passed are left out."} ==
               {unquote(expected_ids), unquote(says_left_out?)}
    end
  end

  # Discord refuses a dropdown with no option in it.
  test "offers nothing to pick once the start of every date option has passed" do
    assert PickDateChoice.message(event(), ~U[2099-07-01 00:00:00Z]) ==
             {:error, :every_option_passed}
  end

  # A setup card drawn before the event moved on still offers Pick date:
  # the reasons are the ones the server refuses a pick with.
  for {status, expected_reason} <- [
        {"draft", :not_published},
        {"gauging_interest", :no_poll},
        {"picking_a_date", :no_poll},
        {"scheduled", :already_scheduled},
        {"took_place", :already_took_place},
        {"settling_up", :already_took_place},
        {"done", :already_took_place},
        {"cancelled", :already_cancelled}
      ] do
    test "offers nothing to pick for an event that is #{status}, with no date poll: #{expected_reason}" do
      event = event(%{status: unquote(status), date_poll: nil})

      assert PickDateChoice.message(event, @before_all) == {:error, unquote(expected_reason)}
    end
  end

  defp event(changes \\ %{}) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "",
        status: "picking_a_date",
        mode: :call_for_interest,
        schedule: nil,
        date_poll: poll("open")
      },
      changes
    )
  end

  defp poll(status) do
    %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: status,
      deadline_at: ~U[2099-06-10 16:00:00Z],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      bump_every_day: false,
      leader: {:clear_leader, @saturday_id},
      options: [
        %{option_id: @saturday_id, starts_at: @saturday, yes_count: 3, if_needed_count: 1},
        %{
          option_id: @sunday_id,
          starts_at: ~U[2099-06-14 16:00:00Z],
          yes_count: 1,
          if_needed_count: 0
        },
        %{
          option_id: @monday_id,
          starts_at: ~U[2099-06-15 16:00:00Z],
          yes_count: 0,
          if_needed_count: 0
        }
      ]
    }
  end
end
