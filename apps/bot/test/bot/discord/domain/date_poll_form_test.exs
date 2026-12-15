defmodule Bot.Discord.Domain.DatePollFormTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Domain.SetupCard

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @typed %{
    "options" => "2027-07-03 19:30\n2027-07-04 14:00",
    "duration" => "4h",
    "time_zone" => "Europe/Lisbon",
    "deadline" => "2027-06-26 20:00"
  }
  @nothing_picked %{"settings" => []}
  @auto_accept_label "Auto-accept the clear leader"
  @stated %{
    options: ["2027-07-03T19:30", "2027-07-04T14:00"],
    duration_minutes: 240,
    time_zone: "Europe/Lisbon",
    deadline_at_local: "2027-06-26T20:00",
    bump_every_day: false,
    auto_accept: false
  }

  # The custom ID ties the form to the event, and the router routes its
  # action: this pins it, with the five fields and the two boxes of
  # Poll settings, unchecked.
  test "is the form open_date_poll:<event_id>: Options, Duration, Time zone, Deadline and Poll settings, two boxes, Bump every day and Auto-accept the clear leader, unchecked" do
    {:ok, expected_form_id} = ButtonId.new("open_date_poll", @event_id)

    form = DatePollForm.form(@event_id, %{})

    assert {form.form_id, form.title, Enum.map(form.fields, &{&1.kind, &1.id, &1.label}),
            List.last(form.fields).boxes} ==
             {expected_form_id, "Open date poll",
              [
                {:text, "options", "Options"},
                {:text, "duration", "Duration"},
                {:text, "time_zone", "Time zone"},
                {:text, "deadline", "Deadline"},
                {:checkboxes, "settings", "Poll settings"}
              ],
              [
                %{value: "bump_every_day", label: "Bump every day", checked?: false},
                %{value: "auto_accept", label: @auto_accept_label, checked?: false}
              ]}
  end

  # Discord refuses a label over 45 characters and a hint over 100.
  test "keeps every label within 45 characters and every hint within 100" do
    form = DatePollForm.form(@event_id, %{})

    too_long =
      for field <- form.fields,
          String.length(field.label) > 45 or String.length(field.description) > 100,
          do: field.id

    assert too_long == []
  end

  test "prefills Options with the tentative date as its first line, and Duration and Time zone with its own" do
    prefill = %{start: "2026-12-12 19:00", duration_minutes: 150, time_zone: "Europe/Paris"}

    form = DatePollForm.form(@event_id, prefill)

    assert values(form) == %{
             "options" => "2026-12-12 19:00",
             "duration" => "2h30",
             "time_zone" => "Europe/Paris",
             "deadline" => nil
           }
  end

  test "prefills only Time zone, with the zone suggested, for an event with no date" do
    form = DatePollForm.form(@event_id, %{time_zone: "America/New_York"})

    assert values(form) == %{
             "options" => nil,
             "duration" => nil,
             "time_zone" => "America/New_York",
             "deadline" => nil
           }
  end

  test "reads each line as a date option, in the order typed, with the duration, zone and deadline, and each setting off when its box is unchecked" do
    assert DatePollForm.read(@typed, @nothing_picked) == {:ok, @stated}
  end

  for {label, values, bump_every_day, auto_accept} <- [
        {"Bump every day", ["bump_every_day"], true, false},
        {"Auto-accept the clear leader", ["auto_accept"], false, true},
        {"both settings", ["bump_every_day", "auto_accept"], true, true}
      ] do
    test "reads #{label} on, and nothing else, when that is what is checked" do
      picked = %{"settings" => unquote(values)}

      stated = %{
        @stated
        | bump_every_day: unquote(bump_every_day),
          auto_accept: unquote(auto_accept)
      }

      assert DatePollForm.read(@typed, picked) == {:ok, stated}
    end
  end

  # A form whose Poll settings came back with nothing at all reads as
  # one with no box checked.
  test "reads every setting off when Poll settings is not handed back" do
    assert DatePollForm.read(@typed, %{}) == {:ok, @stated}
  end

  test "reads two options on the same day at different times as two options" do
    typed = %{@typed | "options" => "2027-07-03 14:00\n2027-07-03 19:30"}

    assert DatePollForm.read(typed, @nothing_picked) ==
             {:ok, %{@stated | options: ["2027-07-03T14:00", "2027-07-03T19:30"]}}
  end

  # Windows line ends, spaces around a line and lines left empty are how
  # a list gets pasted.
  test "skips empty lines and trims each line, whatever ends the lines" do
    typed = %{@typed | "options" => "  2027-07-03 19:30 \r\n\r\n2027-07-04 14:00\n\n"}

    assert DatePollForm.read(typed, @nothing_picked) == {:ok, @stated}
  end

  # The count is among the lines that hold something, which is what the
  # member sees as their list.
  test "refuses a line that is no date, naming its place among the lines typed" do
    typed = %{@typed | "options" => "2027-07-03 19:30\n\nnext Saturday\n2027-07-04 14:00"}

    assert DatePollForm.read(typed, @nothing_picked) == {:error, {:invalid_option, 2}}
  end

  for {field, typed, read_error} <- [
        {"duration", "a while", :invalid_duration},
        {"time_zone", "   ", :missing_time_zone},
        {"deadline", "26 June", :invalid_deadline}
      ] do
    test "refuses #{field} typed as #{inspect(typed)} as #{inspect(read_error)}" do
      typed = Map.put(@typed, unquote(field), unquote(typed))

      assert DatePollForm.read(typed, @nothing_picked) == {:error, unquote(read_error)}
    end
  end

  for {reason, field} <- [
        {{:invalid_option, 3}, "Options, line 3"},
        {{:refused_options, "a date poll has from 2 to 25 date options"}, "Options"},
        {{:refused_option, 2, "the date option is in the past"}, "Options, line 3"},
        {:invalid_duration, "Duration"},
        {:refused_duration, "Duration"},
        {:missing_time_zone, "Time zone"},
        {:unknown_time_zone, "Time zone"},
        {:invalid_deadline, "Deadline"},
        {{:refused_deadline, "the deadline is in the past"}, "Deadline"}
      ] do
    test "names #{field} when the poll was not opened for #{inspect(reason)}, with Try again opening the form anew" do
      reason = unquote(Macro.escape(reason))
      {:ok, try_again} = ButtonId.new("open_date_poll_again", @event_id)

      assert {DatePollForm.failure(reason) =~ "Could not open the date poll: #{unquote(field)}:",
              DatePollForm.failure_controls(reason, @event_id)} ==
               {true, [%{label: "Try again", button_id: try_again}]}
    end
  end

  test "says the server's words for options it refuses" do
    why = "the date option repeats an earlier one"

    assert DatePollForm.failure({:refused_option, 1, why}) ==
             "Could not open the date poll: Options, line 2: #{why}."
  end

  test "says the deadline must be in the future and before the first date option when the server refuses it" do
    assert DatePollForm.failure({:refused_deadline, "the deadline is in the past"}) =~
             "The deadline must be in the future and before the first date option."
  end

  # A form left open from a card drawn before another organizer opened a
  # poll: the poll's options and deadline change only by closing it first.
  test "says to close the open poll first when one is open" do
    assert DatePollForm.failure(:poll_already_open) ==
             "Could not open the date poll: a date poll is already open on this event. Refresh " <>
               "the setup card and close it there first, if you want another one. " <>
               SetupCard.open_again()
  end

  # What another submission cannot put right offers none.
  for reason <- [
        :not_found,
        :not_an_organizer,
        :not_published,
        :poll_already_open,
        :already_scheduled,
        :already_took_place,
        :already_cancelled,
        :rejected
      ] do
    test "offers no Try again when the poll was not opened for #{inspect(reason)}" do
      assert DatePollForm.failure_controls(unquote(reason), @event_id) == []
    end
  end

  for reason <- [:unavailable, :crashed] do
    test "offers Try again when the poll was not opened for #{inspect(reason)}" do
      assert [%{label: "Try again"}] = DatePollForm.failure_controls(unquote(reason), @event_id)
    end
  end

  # Discord cannot open a form in answer to a form, and a custom ID cannot
  # carry what was typed: the refusal shows it, and Try again reads it
  # back from there, so nothing typed is lost.
  test "shows what was entered under a refusal that offers Try again, each field as typed, each box as checked or not" do
    picked = %{"settings" => ["bump_every_day"]}

    assert DatePollForm.entered(:invalid_duration, @typed, picked) == %{
             title: "What you entered",
             fields: [
               %{name: "Options", value: "```\n2027-07-03 19:30\n2027-07-04 14:00\n```"},
               %{name: "Duration", value: "```\n4h\n```"},
               %{name: "Time zone", value: "```\nEurope/Lisbon\n```"},
               %{name: "Deadline", value: "```\n2027-06-26 20:00\n```"},
               %{
                 name: "Poll settings",
                 value: "Bump every day: checked\nAuto-accept the clear leader: unchecked"
               }
             ]
           }
  end

  # Discord refuses an embed field with no value.
  test "leaves a field left empty out of what was entered" do
    typed = %{@typed | "deadline" => "  "}

    %{fields: fields} = DatePollForm.entered(:invalid_deadline, typed, @nothing_picked)

    assert Enum.map(fields, & &1.name) == ["Options", "Duration", "Time zone", "Poll settings"]
  end

  test "shows nothing entered under a refusal that offers no Try again" do
    assert DatePollForm.entered(:not_an_organizer, @typed, @nothing_picked) == nil
  end

  for {label, values, bump_every_day, auto_accept} <- [
        {"Bump every day checked", ["bump_every_day"], true, false},
        {"Auto-accept the clear leader checked", ["auto_accept"], false, true},
        {"both boxes checked", ["bump_every_day", "auto_accept"], true, true}
      ] do
    test "opens the form again with what was entered, read back from the refusal, #{label}" do
      picked = %{"settings" => unquote(values)}
      %{fields: fields} = DatePollForm.entered(:invalid_duration, @typed, picked)

      form = DatePollForm.form_again(@event_id, fields)

      assert {form.form_id == DatePollForm.form(@event_id, %{}).form_id, values(form),
              checked(form)} ==
               {true,
                %{
                  "options" => "2027-07-03 19:30\n2027-07-04 14:00",
                  "duration" => "4h",
                  "time_zone" => "Europe/Lisbon",
                  "deadline" => "2027-06-26 20:00"
                },
                %{
                  "bump_every_day" => unquote(bump_every_day),
                  "auto_accept" => unquote(auto_accept)
                }}
    end
  end

  # A refusal posted by a bot older than the auto-accept setting shows
  # Bump every day alone, and its Try again button still works.
  test "opens the form again with Bump every day as a refusal that shows no other setting has it" do
    fields = [%{name: "Poll settings", value: "Bump every day: checked"}]

    form = DatePollForm.form_again(@event_id, fields)

    assert checked(form) == %{"bump_every_day" => true, "auto_accept" => false}
  end

  # A field the refusal does not show, or shows in a shape the bot did
  # not write, opens empty: the member types it again.
  test "opens the form again with a field empty when the refusal does not hold it" do
    fields = [%{name: "Duration", value: "4h"}, %{name: "Time zone", value: "```\nUTC\n```"}]

    form = DatePollForm.form_again(@event_id, fields)

    assert {values(form), checked(form)} ==
             {%{"options" => nil, "duration" => nil, "time_zone" => "UTC", "deadline" => nil},
              %{"bump_every_day" => false, "auto_accept" => false}}
  end

  # What was typed comes back whatever it holds, a code fence included.
  test "reads back a field that holds a code fence as typed" do
    typed = %{@typed | "options" => "```\n2027-07-03 19:30"}
    %{fields: fields} = DatePollForm.entered(:invalid_duration, typed, @nothing_picked)

    form = DatePollForm.form_again(@event_id, fields)

    assert values(form)["options"] == "```\n2027-07-03 19:30"
  end

  defp values(form) do
    for %{kind: :text} = field <- form.fields, into: %{}, do: {field.id, field.value}
  end

  defp checked(form), do: Map.new(List.last(form.fields).boxes, &{&1.value, &1.checked?})
end
