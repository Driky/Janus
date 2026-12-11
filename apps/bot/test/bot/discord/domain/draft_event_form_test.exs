defmodule Bot.Discord.Domain.DraftEventFormTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm

  # Discord keeps nothing of a form but its custom ID, which a submission
  # hands back: the router routes exactly these actions, so this pins them.
  test "the New event form's action is draft_event, and the Call for interest form's draft_call_for_interest" do
    assert {DraftEventForm.action(:fixed_date), DraftEventForm.action(:call_for_interest)} ==
             {"draft_event", "draft_call_for_interest"}
  end

  # The Draft again form's action, tied to the draft, which the router
  # routes too: this pins it.
  test "the Draft again form's action is draft_again" do
    assert DraftEventForm.draft_again_action(:fixed_date) == "draft_again"
  end

  # A fixed date needs its start, duration and time zone, which Discord
  # then asks for before it lets the form be submitted. The time zone is
  # prefilled with the zone the server suggests.
  test "the fixed date form asks for a title, a description, and a start, a duration and a time zone all required" do
    time_zone = "Europe/Paris"
    {:ok, expected_form_id} = ButtonId.new("draft_event")

    expected_form = %{
      form_id: expected_form_id,
      title: "New event",
      fields: [
        %{
          id: "title",
          label: "Title",
          style: :short,
          required?: true,
          min_length: 1,
          max_length: 100,
          placeholder: nil,
          value: nil
        },
        %{
          id: "description",
          label: "Description",
          style: :paragraph,
          required?: false,
          min_length: 0,
          max_length: 4000,
          placeholder: nil,
          value: nil
        },
        %{
          id: "start",
          label: "Start (YYYY-MM-DD HH:MM, 24h)",
          style: :short,
          required?: true,
          min_length: 16,
          max_length: 20,
          placeholder: "2027-03-14 19:30",
          value: nil
        },
        %{
          id: "duration",
          label: "Duration (such as 2h30, 90m or 1d)",
          style: :short,
          required?: true,
          min_length: 2,
          max_length: 20,
          placeholder: "2h30",
          value: nil
        },
        %{
          id: "time_zone",
          label: "Time zone (IANA, e.g. Europe/Paris)",
          style: :short,
          required?: true,
          min_length: 1,
          max_length: 64,
          placeholder: "Europe/Paris",
          value: time_zone
        }
      ]
    }

    assert DraftEventForm.form(:fixed_date, %{time_zone: time_zone}) == expected_form
  end

  # A call for interest's date is tentative and optional, which its
  # labels say within Discord's 45 characters, and the start's example
  # says how to leave the date out, since drafting again prefills the
  # duration. The time zone is prefilled with the zone the server
  # suggests.
  test "the call for interest form asks for a title, a description, and a tentative start, duration and time zone all optional" do
    time_zone = "Europe/Paris"
    {:ok, expected_form_id} = ButtonId.new("draft_call_for_interest")

    expected_form = %{
      form_id: expected_form_id,
      title: "Call for interest",
      fields: [
        %{
          id: "title",
          label: "Title",
          style: :short,
          required?: true,
          min_length: 1,
          max_length: 100,
          placeholder: nil,
          value: nil
        },
        %{
          id: "description",
          label: "Description",
          style: :paragraph,
          required?: false,
          min_length: 0,
          max_length: 4000,
          placeholder: nil,
          value: nil
        },
        %{
          id: "start",
          label: "Tentative start, optional (YYYY-MM-DD HH:MM)",
          style: :short,
          required?: false,
          min_length: 16,
          max_length: 20,
          placeholder:
            "24h, such as 2027-03-14 19:30. Leave it and Duration empty for no date yet",
          value: nil
        },
        %{
          id: "duration",
          label: "Tentative duration, optional (such as 2h30)",
          style: :short,
          required?: false,
          min_length: 2,
          max_length: 20,
          placeholder: "2h30",
          value: nil
        },
        %{
          id: "time_zone",
          label: "Time zone, optional (IANA, e.g. Europe/Paris)",
          style: :short,
          required?: false,
          min_length: 1,
          max_length: 64,
          placeholder: "Europe/Paris",
          value: time_zone
        }
      ]
    }

    assert DraftEventForm.form(:call_for_interest, %{time_zone: time_zone}) == expected_form
  end

  # A fixed date's Draft again form is the New event form, prefilled the same way,
  # under its own custom ID, tied to the draft it is prefilled from, so a
  # refused submission's Try again can draft again from that draft.
  test "the Draft again form is the New event form, prefilled, under draft_again tied to the draft" do
    event_id = "0193f1a2-0000-7def-8123-456789abcdef"
    expected_custom_id = "draft_again:#{event_id}"

    expected_values = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "start" => nil,
      "duration" => "2h30",
      "time_zone" => "Europe/Paris"
    }

    prefill = %{
      title: "Picnic by the lake",
      description: "Bring something to share.",
      duration_minutes: 150,
      time_zone: "Europe/Paris"
    }

    new_event_form = DraftEventForm.form(:fixed_date, prefill)

    form = DraftEventForm.draft_again_form(:fixed_date, event_id, prefill)

    assert ButtonId.encode(form.form_id) == expected_custom_id
    assert Map.delete(form, :form_id) == Map.delete(new_event_form, :form_id)
    assert Map.new(form.fields, &{&1.id, &1.value}) == expected_values
  end

  # Drafting again prefills the form from the draft, so the member only
  # types a new start.
  test "prefills the title and description of the draft drafted again from" do
    expected_values = {"Picnic by the lake", "Bring something to share."}

    form =
      DraftEventForm.form(:fixed_date, %{
        title: "Picnic by the lake",
        description: "Bring something to share."
      })

    assert {field_value(form, "title"), field_value(form, "description")} == expected_values
  end

  # Discord may refuse a text input whose value is empty, and an empty
  # description comes back empty anyway.
  test "leaves the description without a value for a draft with none" do
    form = DraftEventForm.form(:fixed_date, %{title: "Picnic by the lake", description: ""})

    assert field_value(form, "description") == nil
  end

  # Drafting again prefills the draft's duration in the notation the
  # member types, the largest units first, minutes after hours leaving out
  # their m as the field's example does.
  for {minutes, expected_value} <- [
        {45, "45m"},
        {60, "1h"},
        {90, "1h30"},
        {150, "2h30"},
        {1_440, "1d"},
        {1_470, "1d30m"},
        {1_680, "1d4h"},
        {1_695, "1d4h15"}
      ] do
    test "prefills a duration of #{minutes} minutes as #{expected_value}" do
      expected_value = unquote(expected_value)

      form = DraftEventForm.form(:fixed_date, %{duration_minutes: unquote(minutes)})

      assert field_value(form, "duration") == expected_value
    end
  end

  # A member who submits the prefilled form as it is drafts the same
  # duration, whatever it is within the bounds the server takes.
  property "prefills every duration so that the form reads it back to the same minutes" do
    check all minutes <- integer(1..43_200) do
      form = DraftEventForm.form(:fixed_date, %{duration_minutes: minutes})

      assert DraftEventForm.parse_duration(field_value(form, "duration")) == {:ok, minutes}
    end
  end

  # A field left empty, as the optional description may be, comes back
  # empty, or not at all.
  test "reads a submitted form into the draft it asks for" do
    submitted = %{
      "title" => "Picnic by the lake",
      "start" => "2027-03-14 19:30",
      "duration" => "2h30",
      "time_zone" => " Europe/Paris "
    }

    expected_draft = %{
      title: "Picnic by the lake",
      description: "",
      mode: :fixed_date,
      schedule: %{
        starts_at_local: "2027-03-14T19:30",
        duration_minutes: 150,
        time_zone: "Europe/Paris"
      }
    }

    assert DraftEventForm.read(:fixed_date, submitted) == {:ok, expected_draft}
  end

  # A call for interest may carry a tentative date, read as a fixed date
  # is, the draft staying a call for interest.
  test "reads a call for interest form with a start into a call for interest with that tentative date" do
    submitted = %{
      "title" => "Picnic by the lake",
      "start" => "2027-03-14 19:30",
      "duration" => "2h30",
      "time_zone" => "Europe/Paris"
    }

    expected_draft = %{
      title: "Picnic by the lake",
      description: "",
      mode: :call_for_interest,
      schedule: %{
        starts_at_local: "2027-03-14T19:30",
        duration_minutes: 150,
        time_zone: "Europe/Paris"
      }
    }

    assert DraftEventForm.read(:call_for_interest, submitted) == {:ok, expected_draft}
  end

  # The fixed date form requires its start, so an empty one, which only
  # a forged submission could hand back, is no date and no call for
  # interest either: the bot refuses it as a start it cannot read.
  for {label, start} <- [
        {"an empty start", %{"start" => ""}},
        {"a start of spaces only", %{"start" => String.duplicate(" ", 16)}},
        {"no start handed back", %{}}
      ] do
    test "refuses a fixed date form with #{label}, with or without a duration, as a start it cannot read" do
      submitted =
        Map.merge(
          %{"title" => "Picnic by the lake", "time_zone" => "Europe/Paris"},
          unquote(Macro.escape(start))
        )

      results =
        for duration <- ["", "2h30"],
            do: DraftEventForm.read(:fixed_date, Map.put(submitted, "duration", duration))

      assert results == [{:error, :invalid_start}, {:error, :invalid_start}]
    end
  end

  # A call for interest leaving the start and duration empty has no
  # date: what the time zone holds is ignored, the zone usually being
  # prefilled. A start of spaces only is empty (Discord hands back one of
  # 16 at least, the field's min_length), and Discord may hand back an
  # empty field or none.
  for {label, start} <- [
        {"an empty start", %{"start" => ""}},
        {"a start of spaces only", %{"start" => String.duplicate(" ", 16)}},
        {"no start handed back", %{}}
      ] do
    test "reads a call for interest form with #{label} and no duration as having no schedule, whatever its zone" do
      submitted =
        Map.merge(
          %{
            "title" => "Picnic by the lake",
            "description" => "Bring something to share.",
            "duration" => "",
            "time_zone" => "Europe/Paris"
          },
          unquote(Macro.escape(start))
        )

      expected_draft = %{
        title: "Picnic by the lake",
        description: "Bring something to share.",
        mode: :call_for_interest,
        schedule: nil
      }

      assert DraftEventForm.read(:call_for_interest, submitted) == {:ok, expected_draft}
    end
  end

  # A duration typed with no start in a call for interest form is a
  # tentative date whose start was forgotten, or a prefilled duration left
  # in (drafting again prefills it): the bot cannot tell which, so it
  # refuses it rather than drop the duration. The time zone, usually
  # prefilled, plays no part.
  for {label, start} <- [
        {"an empty start", %{"start" => ""}},
        {"no start handed back", %{}}
      ] do
    test "refuses a call for interest form with #{label} but a duration, as missing its start" do
      submitted =
        Map.merge(
          %{
            "title" => "Picnic by the lake",
            "description" => "Bring something to share.",
            "duration" => "2h30",
            "time_zone" => "Europe/Paris"
          },
          unquote(Macro.escape(start))
        )

      assert DraftEventForm.read(:call_for_interest, submitted) == {:error, :missing_start}
    end
  end

  # A date, fixed or tentative, needs its duration and time zone, which
  # only the fixed date form requires of Discord. A field of spaces only
  # is empty, and Discord may hand back none.
  for mode <- [:fixed_date, :call_for_interest],
      {label, changes, expected_error} <- [
        {"a start but no duration", %{"duration" => ""}, :missing_duration},
        {"a start but no duration handed back", %{"duration" => nil}, :missing_duration},
        {"a start but a time zone of spaces only", %{"time_zone" => "  "}, :missing_time_zone},
        {"a start but neither a duration nor a time zone", %{"duration" => "", "time_zone" => ""},
         :missing_duration_and_time_zone}
      ] do
    test "refuses a #{mode} form with #{label}, naming what is missing" do
      submitted =
        %{
          "title" => "Picnic by the lake",
          "start" => "2027-03-14 19:30",
          "duration" => "2h30",
          "time_zone" => "Europe/Paris"
        }
        |> Map.merge(unquote(Macro.escape(changes)))
        |> Map.reject(fn {_id, typed} -> typed == nil end)

      assert DraftEventForm.read(unquote(mode), submitted) == {:error, unquote(expected_error)}
    end
  end

  for mode <- [:fixed_date, :call_for_interest],
      {label, changes, expected_error} <- [
        {"a start in another order", %{"start" => "14/03/2027 19:30"}, :invalid_start},
        {"a duration without units", %{"duration" => "150"}, :invalid_duration}
      ] do
    test "refuses a #{mode} form with #{label}" do
      submitted =
        Map.merge(
          %{
            "title" => "Picnic by the lake",
            "description" => "",
            "start" => "2027-03-14 19:30",
            "duration" => "2h30",
            "time_zone" => "Europe/Paris"
          },
          unquote(Macro.escape(changes))
        )

      assert DraftEventForm.read(unquote(mode), submitted) == {:error, unquote(expected_error)}
    end
  end

  # A form with several problems is refused for the first only, in the
  # order `read/2` documents: in a call for interest form, a duration with
  # no start, whatever it holds; then a start it cannot read; then a
  # duration or time zone missing; then a duration it cannot read, refused
  # on the next submit.
  for {mode, label, changes, expected_error} <- [
        {:call_for_interest, "an unreadable duration, no start and no time zone",
         %{"start" => "", "duration" => "150", "time_zone" => ""}, :missing_start},
        {:fixed_date, "an unreadable duration, no start and no time zone",
         %{"start" => "", "duration" => "150", "time_zone" => ""}, :invalid_start},
        {:fixed_date, "an unreadable start and no duration",
         %{"start" => "14/03/2027 19:30", "duration" => ""}, :invalid_start},
        {:call_for_interest, "an unreadable start and no duration",
         %{"start" => "14/03/2027 19:30", "duration" => ""}, :invalid_start},
        {:fixed_date, "an unreadable duration and no time zone",
         %{"duration" => "150", "time_zone" => ""}, :missing_time_zone},
        {:call_for_interest, "an unreadable duration and no time zone",
         %{"duration" => "150", "time_zone" => ""}, :missing_time_zone}
      ] do
    test "refuses a #{mode} form with #{label} for the first of its problems" do
      submitted =
        Map.merge(
          %{
            "title" => "Picnic by the lake",
            "description" => "",
            "start" => "2027-03-14 19:30",
            "duration" => "2h30",
            "time_zone" => "Europe/Paris"
          },
          unquote(Macro.escape(changes))
        )

      assert DraftEventForm.read(unquote(mode), submitted) == {:error, unquote(expected_error)}
    end
  end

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

  defp field_value(form, id), do: Enum.find(form.fields, &(&1.id == id)).value
end
