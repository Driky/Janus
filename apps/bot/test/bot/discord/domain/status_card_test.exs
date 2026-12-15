defmodule Bot.Discord.Domain.StatusCardTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.StatusCard

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  test "titles the post with the event's title" do
    expected_title = "Picnic by the lake"

    assert StatusCard.post_title(event()) == expected_title
  end

  # The server caps a title at 100 graphemes, which can be more characters
  # than the 100 Discord takes in a post's name: an accented letter written
  # as a letter and a combining accent is one grapheme and two characters.
  # The cut never splits a grapheme.
  test "cuts a title Discord would refuse as a post name to its first 100 characters, whole graphemes only" do
    accented = "e\u0301"
    title = String.duplicate(accented, 100)
    expected_title = String.duplicate(accented, 50)

    assert StatusCard.post_title(event(%{title: title})) == expected_title
  end

  # Discord trims the whitespace ending a post's name, so a name the cut
  # leaves ending in a space would never match the post's name as Discord
  # stores it.
  test "trims the whitespace a cut leaves at the end of the post title" do
    words = String.duplicate("a", 99)
    title = words <> " lake"

    assert StatusCard.post_title(event(%{title: title})) == words
  end

  # One grapheme can hold more than 100 characters (a letter with a long
  # run of combining marks), and Discord refuses an empty post name: the
  # cut then falls back to the first 100 characters, splitting it.
  test "cuts by characters when not even the first grapheme fits in the post title" do
    grapheme = "e" <> String.duplicate("\u0301", 120)
    expected_title = "e" <> String.duplicate("\u0301", 99)

    assert StatusCard.post_title(event(%{title: grapheme})) == expected_title
  end

  # Discord takes at most 256 characters in an embed's title, and the
  # server's 100 graphemes can be more: four characters each here.
  test "cuts the card's title to the 256 characters Discord takes, ending it with an ellipsis" do
    grapheme = "e\u0301\u0302\u0303"
    title = String.duplicate(grapheme, 100)
    expected_title = String.duplicate(grapheme, 63) <> "\u2026"

    assert StatusCard.card(event(%{title: title})).title == expected_title
  end

  # Paris is on UTC+1 in December. The footer is the post marker.
  test "shows the event's title, description, when, duration, place (Where), Going, Interested and Declined counts and organizers, with the post marker as its footer" do
    expected_card = %{
      title: "Picnic by the lake",
      description: "Bring something to share.",
      fields: [
        %{
          name: "When",
          value:
            "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris\n" <>
              "In your time zone: <t:1797098400:F> (<t:1797098400:R>)"
        },
        %{name: "Duration", value: "3 hours"},
        %{name: "Where", value: "No place set yet."},
        %{name: "Going", value: "0"},
        %{name: "Interested", value: "0"},
        %{name: "Declined", value: "0"},
        %{name: "Organizers", value: "<@80351110224678912>"}
      ],
      footer: "Event ID #{@event_id}"
    }

    card = StatusCard.card(event())

    assert Map.delete(card, :controls) == expected_card
  end

  # The count the server gives, between where the event takes place and
  # who organizes it.
  test "shows how many participants are Interested after the place and before the organizers" do
    expected_fields = [
      %{name: "When", value: "No date yet."},
      %{name: "Where", value: "No place set yet."},
      %{name: "Going", value: "0"},
      %{name: "Interested", value: "2"},
      %{name: "Declined", value: "0"},
      %{name: "Organizers", value: "<@80351110224678912>"}
    ]

    card = StatusCard.card(event(%{mode: :call_for_interest, schedule: nil, interested_count: 2}))

    assert card.fields == expected_fields
  end

  # The headcount, while plus-ones do not exist: the attendees, as the
  # server counts them, apart from those only Interested and before them,
  # as the design lists the counts.
  test "shows how many participants are Going, before the Interested count" do
    expected_fields = [
      %{name: "When", value: "No date yet."},
      %{name: "Where", value: "No place set yet."},
      %{name: "Going", value: "3"},
      %{name: "Interested", value: "2"},
      %{name: "Declined", value: "0"},
      %{name: "Organizers", value: "<@80351110224678912>"}
    ]

    card =
      StatusCard.card(
        event(%{mode: :call_for_interest, schedule: nil, interested_count: 2, going_count: 3})
      )

    assert card.fields == expected_fields
  end

  # Those who said they are not coming, as the server counts them, whether
  # or not they were on the roster before: after the Interested count, as
  # the design lists the counts.
  test "shows how many participants are Declined, after the Interested count" do
    expected_fields = [
      %{name: "When", value: "No date yet."},
      %{name: "Where", value: "No place set yet."},
      %{name: "Going", value: "3"},
      %{name: "Interested", value: "2"},
      %{name: "Declined", value: "4"},
      %{name: "Organizers", value: "<@80351110224678912>"}
    ]

    card =
      StatusCard.card(
        event(%{
          mode: :call_for_interest,
          schedule: nil,
          interested_count: 2,
          going_count: 3,
          declined_count: 4
        })
      )

    assert card.fields == expected_fields
  end

  # A scheduled event also offers Going, between Interested and Can't make
  # it: its date is fixed for good, so a participant on the roster can
  # commit. The custom IDs already posted keep their action and event, so
  # this pins them, as an event scheduled before the server numbered its
  # date still draws them.
  test "has Interested, declare_interest:<event_id>, then Going, confirm_attendance:<event_id>, then Can't make it, decline_participation:<event_id>, then Details, open_event_view:<event_id>, while the event is scheduled" do
    {:ok, interested_button_id} = ButtonId.decode("declare_interest:#{@event_id}")
    {:ok, going_button_id} = ButtonId.decode("confirm_attendance:#{@event_id}")
    {:ok, decline_button_id} = ButtonId.decode("decline_participation:#{@event_id}")
    {:ok, details_button_id} = ButtonId.decode("open_event_view:#{@event_id}")

    expected_controls = [
      %{label: "Interested", button_id: interested_button_id},
      %{label: "Going", button_id: going_button_id},
      %{label: "Can't make it", button_id: decline_button_id},
      %{label: "Details", button_id: details_button_id}
    ]

    card = StatusCard.card(event(%{status: "scheduled"}))

    assert card.controls == expected_controls
  end

  # Going and Can't make it answer the date the card shows: they carry its
  # number, so a click on a card drawn before the date moved, or queued
  # behind the move, records nothing for a date the member never saw.
  # Interested and Details answer no date, and carry none.
  test "draws Going and Can't make it of a scheduled event with the number of its date, confirm_attendance:<event_id>:<schedule_event_version>" do
    schedule_event_version = 5
    {:ok, interested_button_id} = ButtonId.decode("declare_interest:#{@event_id}")
    {:ok, going_button_id} = ButtonId.decode("confirm_attendance:#{@event_id}:5")
    {:ok, decline_button_id} = ButtonId.decode("decline_participation:#{@event_id}:5")
    {:ok, details_button_id} = ButtonId.decode("open_event_view:#{@event_id}")

    expected_controls = [
      %{label: "Interested", button_id: interested_button_id},
      %{label: "Going", button_id: going_button_id},
      %{label: "Can't make it", button_id: decline_button_id},
      %{label: "Details", button_id: details_button_id}
    ]

    card =
      StatusCard.card(
        event(%{status: "scheduled", schedule_event_version: schedule_event_version})
      )

    assert card.controls == expected_controls
  end

  # Participants learn where the event happens from its post: the place as
  # its organizers wrote it, after when it takes place. Discord refuses a
  # field whose value is empty once trimmed, so a blank place reads as
  # none, as on the Overview tab.
  for {label, place, expected_value} <- [
        {"its place", "The boathouse, north shore", "The boathouse, north shore"},
        {"that no place is set yet, with none", nil, "No place set yet."},
        {"that no place is set yet, with a blank one", " \n ", "No place set yet."}
      ] do
    test "shows #{label} in a field named Where, after its duration and before the counts" do
      expected_names = [
        "When",
        "Duration",
        "Where",
        "Going",
        "Interested",
        "Declined",
        "Organizers"
      ]

      expected_field = %{name: "Where", value: unquote(expected_value)}

      card = StatusCard.card(event(%{place: unquote(place)}))

      assert {Enum.map(card.fields, & &1.name), Enum.at(card.fields, 2)} ==
               {expected_names, expected_field}
    end
  end

  # Every other status the post is drawn for but Cancelled and Done offers
  # Interested and Can't make it, the server saying whether the event
  # still takes either answer, and Details, which opens the clicker's
  # personal event view, but not Going: a call for interest's tentative
  # date and a date poll's options may still move, and an event that took
  # place is over. A done event takes no answer. The custom IDs already posted keep their action and
  # event, so this pins them.
  for status <- ~w(gauging_interest picking_a_date took_place settling_up) do
    test "has Interested, declare_interest:<event_id>, then Can't make it, decline_participation:<event_id>, then Details, open_event_view:<event_id>, while the event is #{status}" do
      {:ok, interested_button_id} = ButtonId.decode("declare_interest:#{@event_id}")
      {:ok, decline_button_id} = ButtonId.decode("decline_participation:#{@event_id}")
      {:ok, details_button_id} = ButtonId.decode("open_event_view:#{@event_id}")

      expected_controls = [
        %{label: "Interested", button_id: interested_button_id},
        %{label: "Can't make it", button_id: decline_button_id},
        %{label: "Details", button_id: details_button_id}
      ]

      card = StatusCard.card(event(%{status: unquote(status)}))

      assert card.controls == expected_controls
    end
  end

  # The Vote button opens the clicker's Dates tab, privately. The posts
  # drawn keep its action and event, so this pins them.
  test "has Vote, open_dates_tab:<event_id>, between Can't make it and Details, while the event's date poll is open" do
    card = StatusCard.card(picking_a_date(date_poll()))

    assert Enum.map(card.controls, &{&1.label, ButtonId.encode(&1.button_id)}) == [
             {"Interested", "declare_interest:#{@event_id}"},
             {"Can't make it", "decline_participation:#{@event_id}"},
             {"Vote", "open_dates_tab:#{@event_id}"},
             {"Details", "open_event_view:#{@event_id}"}
           ]
  end

  # A closed poll takes no vote. The buttons of an event that no longer
  # picks a date, which comes with no poll, are pinned above and below,
  # status by status, with no Vote among them.
  test "has no Vote once the date poll is closed" do
    card = StatusCard.card(picking_a_date(date_poll(%{status: "closed"})))

    assert Enum.map(card.controls, & &1.label) == ["Interested", "Can't make it", "Details"]
  end

  # Whoever opens the post sees first that the event is off: the line
  # leads the description, which comes right under the title.
  test "says a cancelled event is off at the top of its description" do
    expected_description = "Cancelled: this event is off.\n\nBring something to share."

    card = StatusCard.card(event(%{status: "cancelled"}))

    assert card.description == expected_description
  end

  # While the bot holds back the event's domain events behind a failed
  # critical handler, its organizers are told, in the card's tone, that
  # nothing they do is lost.
  test "says a frozen event's updates are paused at the top of its description" do
    expected_description =
      "Updates to this event are paused while a problem is fixed. Nothing you do is lost." <>
        "\n\nBring something to share."

    card = StatusCard.card(event(%{frozen: true}))

    assert card.description == expected_description
  end

  # Holding back an Event's domain events pauses its updates, not what
  # its card offers: the counts the server gave stay, and the answer
  # buttons stay, since the server still records every answer.
  test "keeps the counts and the Interested, Going, Can't make it and Details buttons of a frozen scheduled event" do
    {:ok, interested_button_id} = ButtonId.decode("declare_interest:#{@event_id}")
    {:ok, going_button_id} = ButtonId.decode("confirm_attendance:#{@event_id}")
    {:ok, decline_button_id} = ButtonId.decode("decline_participation:#{@event_id}")
    {:ok, details_button_id} = ButtonId.decode("open_event_view:#{@event_id}")

    expected_counts = [
      %{name: "Going", value: "3"},
      %{name: "Interested", value: "2"},
      %{name: "Declined", value: "4"}
    ]

    expected_controls = [
      %{label: "Interested", button_id: interested_button_id},
      %{label: "Going", button_id: going_button_id},
      %{label: "Can't make it", button_id: decline_button_id},
      %{label: "Details", button_id: details_button_id}
    ]

    card =
      StatusCard.card(
        event(%{frozen: true, interested_count: 2, going_count: 3, declined_count: 4})
      )

    counts = Enum.filter(card.fields, &(&1.name in ["Going", "Interested", "Declined"]))

    assert {counts, card.controls} == {expected_counts, expected_controls}
  end

  # Whoever opens the post of an event archived as done sees first that
  # it is over, as a cancelled one's says it is off.
  test "says a done event took place at the top of its description" do
    expected_description = "Done: this event took place.\n\nBring something to share."

    card = StatusCard.card(event(%{status: "done"}))

    assert card.description == expected_description
  end

  # A cancelled event takes no more interest, nor a done one, so their
  # card offers no Interested button; Details still shows the clicker what
  # the event was.
  for status <- ~w(cancelled done) do
    test "has only Details, open_event_view:<event_id>, once the event is #{status}" do
      {:ok, details_button_id} = ButtonId.decode("open_event_view:#{@event_id}")
      expected_controls = [%{label: "Details", button_id: details_button_id}]

      card = StatusCard.card(event(%{status: unquote(status)}))

      assert card.controls == expected_controls
    end
  end

  # An embed's description cannot be empty.
  for {label, description} <- [{"none", ""}, {"only whitespace", "  \n "}] do
    test "says the event has no description when it has #{label}" do
      expected_description = "No description yet."

      card = StatusCard.card(event(%{description: unquote(description)}))

      assert card.description == expected_description
    end
  end

  # The server caps a description at 4000 graphemes, which can be more
  # than the 4096 characters (code points) Discord takes in an embed's
  # description; over it, Discord refuses the post and the event never
  # gets one. The cut keeps whole graphemes and ends with an ellipsis.
  test "cuts a description longer than Discord takes to 4096 characters, ending it with an ellipsis" do
    accented = "e\u0301"
    description = String.duplicate(accented, 4000)
    expected_description = String.duplicate(accented, 2047) <> "\u2026"

    card = StatusCard.card(event(%{description: description}))

    assert card.description == expected_description
  end

  # The line that says a cancelled event is off takes 31 of the 4096
  # characters, so the description is cut shorter after it.
  test "cuts a cancelled event's description so that it fits in 4096 characters after the line saying it is off" do
    accented = "e\u0301"
    description = String.duplicate(accented, 4000)

    expected_description =
      "Cancelled: this event is off.\n\n" <> String.duplicate(accented, 2032) <> "\u2026"

    card = StatusCard.card(event(%{status: "cancelled", description: description}))

    assert card.description == expected_description
  end

  # A call for interest's date is tentative, marked as the setup card and
  # the Overview tab mark it, its values those of a fixed date.
  test "marks a call for interest's date and duration as tentative" do
    fixed = StatusCard.card(event())

    expected_fields = [
      %{Enum.at(fixed.fields, 0) | name: "When (tentative)"},
      %{Enum.at(fixed.fields, 1) | name: "Duration (tentative)"}
    ]

    tentative = %{event().schedule | tentative: true}

    card =
      StatusCard.card(
        event(%{status: "gauging_interest", mode: :call_for_interest, schedule: tentative})
      )

    assert Enum.take(card.fields, 2) == expected_fields
  end

  # Once one of its organizers set the date, a call for interest is
  # scheduled with its date fixed for good: the server says it is no
  # longer tentative, and the card draws it as a fixed date's.
  test "draws the date of a call for interest whose date was set as a fixed date's, unmarked" do
    fixed = StatusCard.card(event())
    date_set = %{event().schedule | tentative: false}

    card = StatusCard.card(event(%{mode: :call_for_interest, schedule: date_set}))

    assert Enum.take(card.fields, 2) == Enum.take(fixed.fields, 2)
  end

  # A call for interest has no date yet, so no duration either.
  test "says an event with no schedule has no date yet" do
    expected_fields = [
      %{name: "When", value: "No date yet."},
      %{name: "Where", value: "No place set yet."},
      %{name: "Going", value: "0"},
      %{name: "Interested", value: "0"},
      %{name: "Declined", value: "0"},
      %{name: "Organizers", value: "<@80351110224678912>"}
    ]

    assert StatusCard.card(event(%{mode: :call_for_interest, schedule: nil})).fields ==
             expected_fields
  end

  # An event picking a date has no schedule: its card shows its date
  # poll where it showed the date. Paris is on UTC+2 in June. The if needed
  # part of a tally is left out at 0.
  test "shows the open date poll of an event picking a date where it showed the date: each date option in the poll's zone and the viewer's with its tally, the leading one marked, the deadline and the duration" do
    [lunch, saturday_evening, sunday_evening] = date_poll().options

    options = [
      %{lunch | yes_count: 3},
      %{saturday_evening | yes_count: 5, if_needed_count: 2},
      sunday_evening
    ]

    poll = date_poll(%{options: options, leader: {:clear_leader, saturday_evening.option_id}})

    expected_fields = [
      %{
        name: "Date options (Europe/Paris, then your time zone)",
        value:
          "Sat 13 Jun 2099, 12:00 · <t:4085028000:f> · 3 yes\n" <>
            "Sat 13 Jun 2099, 18:00 · <t:4085049600:f> · 5 yes · 2 if needed · leads\n" <>
            "Sun 14 Jun 2099, 18:00 · <t:4085136000:f> · nobody yet"
      },
      %{
        name: "Vote by",
        value:
          "Wed 10 Jun 2099, 18:00, Europe/Paris\n" <>
            "In your time zone: <t:4084790400:F> (<t:4084790400:R>)"
      },
      %{name: "Duration", value: "3 hours"}
    ]

    card = StatusCard.card(picking_a_date(poll))

    assert Enum.take(card.fields, 3) == expected_fields
  end

  # Those who vote learn it before they do: the date may be fixed the
  # moment the vote ends.
  test "says after the deadline of an open poll with auto-accept on that the leading date is chosen automatically then" do
    expected_field = %{
      name: "At the deadline",
      value:
        "The leading date is chosen automatically. On a tie, or if nobody is available, " <>
          "the organizers pick the date."
    }

    card = StatusCard.card(picking_a_date(date_poll(%{auto_accept: true})))

    assert Enum.map(Enum.slice(card.fields, 1..3), & &1.name) ==
             ["Vote by", "At the deadline", "Duration"]

    assert Enum.at(card.fields, 2) == expected_field
  end

  # Closed with the event still picking a date, it chose nothing: the
  # date is the organizers' to pick.
  test "says nothing of auto-accept once the poll is closed" do
    poll = date_poll(%{auto_accept: true, status: "closed"})

    card = StatusCard.card(picking_a_date(poll))

    assert Enum.map(Enum.slice(card.fields, 1..2), & &1.name) == ["Date poll", "Duration"]
  end

  # Options equal on both counts are a tie, each marked.
  test "marks the tied date options" do
    [lunch, saturday_evening, sunday_evening] = date_poll().options

    options = [
      %{lunch | yes_count: 2},
      %{saturday_evening | yes_count: 1},
      %{sunday_evening | yes_count: 2}
    ]

    poll =
      date_poll(%{options: options, leader: {:tie, [lunch.option_id, sunday_evening.option_id]}})

    expected_value =
      "Sat 13 Jun 2099, 12:00 · <t:4085028000:f> · 2 yes · tied\n" <>
        "Sat 13 Jun 2099, 18:00 · <t:4085049600:f> · 1 yes\n" <>
        "Sun 14 Jun 2099, 18:00 · <t:4085136000:f> · 2 yes · tied"

    card = StatusCard.card(picking_a_date(poll))

    assert hd(card.fields).value == expected_value
  end

  # A poll holds up to 25 date options, over 50 characters a line: more than
  # the 1024 characters Discord takes in a field's value, and a line cut
  # in the middle would show broken timestamp markup.
  test "goes on in a second field, no line cut, when the date options of a poll do not fit in one" do
    max_field_value = 1024

    options =
      for day <- 1..25 do
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd11",
          starts_at: DateTime.new!(Date.new!(2099, 7, day), ~T[16:00:00]),
          yes_count: 0,
          if_needed_count: 0
        }
      end

    expected_names = ["Date options (Europe/Paris, then your time zone)", "More date options"]

    fields =
      date_poll(%{options: options})
      |> picking_a_date()
      |> StatusCard.card()
      |> Map.fetch!(:fields)
      |> Enum.take(2)

    lines = Enum.flat_map(fields, &String.split(&1.value, "\n"))

    assert {Enum.map(fields, & &1.name), length(lines),
            Enum.all?(lines, &(&1 =~ ~r/:f> · nobody yet$/)),
            Enum.all?(fields, &(String.length(&1.value) <= max_field_value))} ==
             {expected_names, 25, true, true}
  end

  # A closed poll takes no vote and has no deadline to wait for: the
  # event stays picking a date until its organizers pick or set one.
  test "says a closed date poll is closed and that the organizers pick the date, in place of its deadline, under its final tally" do
    [lunch, saturday_evening, sunday_evening] = date_poll().options

    poll =
      date_poll(%{
        status: "closed",
        options: [%{lunch | yes_count: 4}, saturday_evening, sunday_evening],
        leader: {:clear_leader, lunch.option_id}
      })

    expected_fields = [
      %{
        name: "Date options (Europe/Paris, then your time zone)",
        value:
          "Sat 13 Jun 2099, 12:00 · <t:4085028000:f> · 4 yes · leads\n" <>
            "Sat 13 Jun 2099, 18:00 · <t:4085049600:f> · nobody yet\n" <>
            "Sun 14 Jun 2099, 18:00 · <t:4085136000:f> · nobody yet"
      },
      %{name: "Date poll", value: "Closed: the organizers pick the date."}
    ]

    card = StatusCard.card(picking_a_date(poll))

    assert Enum.take(card.fields, 2) == expected_fields
  end

  # The server's time zone database may know a zone the bot's does not
  # yet: the poll's moments then show in UTC, saying so.
  test "writes the date options and the deadline of a poll in UTC, saying so, for a zone the bot does not know" do
    expected_fields = [
      %{
        name: "Date options (UTC, then your time zone)",
        value:
          "Sat 13 Jun 2099, 10:00 · <t:4085028000:f> · nobody yet\n" <>
            "Sat 13 Jun 2099, 16:00 · <t:4085049600:f> · nobody yet\n" <>
            "Sun 14 Jun 2099, 16:00 · <t:4085136000:f> · nobody yet"
      },
      %{
        name: "Vote by",
        value:
          "Wed 10 Jun 2099, 16:00, UTC\n" <>
            "In your time zone: <t:4084790400:F> (<t:4084790400:R>)"
      }
    ]

    card = StatusCard.card(picking_a_date(date_poll(%{time_zone: "Mars/Olympus"})))

    assert Enum.take(card.fields, 2) == expected_fields
  end

  # The server leaves out an organizer whose Person is gone (a merge of two
  # Persons will leave one gone), so it can name none, and Discord refuses
  # a field with an empty value.
  test "says no organizer is known when the server names none" do
    expected_field = %{name: "Organizers", value: "None known."}

    assert List.last(StatusCard.card(event(%{organizers: []})).fields) == expected_field
  end

  # A web-only Person has no Discord account to mention.
  test "names an organizer with no Discord account by their display name, after one it mentions" do
    organizers =
      event().organizers ++
        [
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
            display_name: "Grace",
            discord_user_id: nil
          }
        ]

    expected_field = %{name: "Organizers", value: "<@80351110224678912>, Grace"}

    assert List.last(StatusCard.card(event(%{organizers: organizers})).fields) == expected_field
  end

  # Discord takes at most 1024 characters in a field's value; many
  # organizers, or long display names, can write more. A mention cut in
  # the middle would show as broken markup on the public card, so only
  # the organizers that fit whole are listed, then how many more there are.
  test "lists the organizers that fit whole in the 1024 characters Discord takes in a field, then how many more" do
    organizer_count = 50
    shown_count = 44
    mention = &"<@803511102246781#{100 + &1}>"

    organizers =
      for number <- 1..organizer_count do
        %EventOrganizer{
          person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
          display_name: "Organizer",
          discord_user_id: "803511102246781#{100 + number}"
        }
      end

    expected_value = Enum.map_join(1..shown_count, ", ", mention) <> " and 6 more"

    card = StatusCard.card(event(%{organizers: organizers}))

    assert List.last(card.fields) == %{name: "Organizers", value: expected_value}
  end

  # Discord refuses a message whose embed holds more than 6000 characters
  # in its title, description, field names and values, and footer: with
  # the place and the organizers at a field's longest, the description
  # gives way.
  # The longest date part is a poll's: 25 date options, each with a tally
  # of its own and all of them tied.
  for {label, date_part} <- [
        {"a date", :schedule},
        {"a date poll of 25 date options", :date_poll}
      ] do
    test "stays within the 6000 characters Discord takes in an embed with every part at its longest and #{label}" do
      max_embed = 6000

      organizers =
        for number <- 1..99 do
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
            display_name: String.duplicate("e\u0301", 32) <> Integer.to_string(number),
            discord_user_id: nil
          }
        end

      card =
        StatusCard.card(
          event(%{
            title: String.duplicate("e\u0301\u0302\u0303", 100),
            description: String.duplicate("e\u0301", 4000),
            place: String.duplicate("e\u0301", 1024),
            organizers: organizers,
            frozen: true,
            interested_count: 999_999,
            going_count: 999_999,
            declined_count: 999_999
          })
          |> with_date_part(unquote(date_part))
        )

      parts =
        [card.title, card.description, card.footer] ++
          Enum.flat_map(card.fields, &[&1.name, &1.value])

      assert Enum.sum_by(parts, &length(String.to_charlist(&1))) <= max_embed
    end
  end

  # The tag by its name, as the forum lock spells it; Took place has none.
  for {status, expected} <- [
        {"scheduled", {:ok, "Scheduled"}},
        {"cancelled", {:ok, "Cancelled"}},
        {"took_place", :none}
      ] do
    test "tags the post of an event that is #{status} with its status's tag" do
      assert StatusCard.tag(event(%{status: unquote(status)})) == unquote(expected)
    end
  end

  # An event picking a date with `poll` as its current date poll: it has
  # no schedule while it picks one.
  defp picking_a_date(poll),
    do:
      event(%{
        status: "picking_a_date",
        mode: :call_for_interest,
        schedule: nil,
        date_poll: poll
      })

  # `event` with its date part at its longest: a schedule, or a poll.
  defp with_date_part(event, :schedule), do: event

  defp with_date_part(event, :date_poll) do
    options =
      for day <- 1..25 do
        %{
          option_id: "0193f1a2-7b3c-7def-8123-4567890000#{day + 10}",
          starts_at: DateTime.new!(Date.new!(2099, 9, day), ~T[16:00:00]),
          yes_count: 999_999,
          if_needed_count: 999_999
        }
      end

    poll =
      date_poll(%{
        options: options,
        time_zone: "America/Argentina/ComodRivadavia",
        leader: {:tie, Enum.map(options, & &1.option_id)}
      })

    %{event | status: "picking_a_date", schedule: nil, date_poll: poll}
  end

  # A lunch and two evenings by the lake, voted on until the Wednesday
  # before, as the server gives the poll: its date options earliest first.
  defp date_poll(changes \\ %{}) do
    struct!(
      %DatePoll{
        date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
        status: "open",
        deadline_at: ~U[2099-06-10 16:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        options: [
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd11",
            starts_at: ~U[2099-06-13 10:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          },
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd12",
            starts_at: ~U[2099-06-13 16:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          },
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd13",
            starts_at: ~U[2099-06-14 16:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          }
        ]
      },
      changes
    )
  end

  defp event(changes \\ %{}) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "scheduled",
        mode: :fixed_date,
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        },
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: "1578694137836732426", post_id: nil},
        organizers: [
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f",
            display_name: "Ada",
            discord_user_id: "80351110224678912"
          }
        ]
      },
      changes
    )
  end
end
