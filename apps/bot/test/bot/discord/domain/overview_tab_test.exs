defmodule Bot.Discord.Domain.OverviewTabTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @viewer_person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @viewer_discord_user_id "80351110224678912"
  @other_organizer_person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e20"

  # Paris is on UTC+1 in December. The roster lists the viewer too, in
  # the order its participants joined.
  test "shows the event's title, when, duration, place, who is Going, who is Interested and the viewer's status, with Dates, Withdraw and Refresh" do
    {:ok, withdraw_button_id} = ButtonId.new(OverviewTab.withdraw_action(), @event_id)
    {:ok, refresh_button_id} = ButtonId.new(OverviewTab.refresh_action(), @event_id)
    {:ok, dates_button_id} = ButtonId.new(DatesTab.open_action(), @event_id)

    roster = [
      participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913", "interested"),
      participant(@viewer_person_id, @viewer_discord_user_id, "interested")
    ]

    expected_card = %{
      title: "Picnic by the lake",
      fields: [
        %{
          name: "When",
          value:
            "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris\n" <>
              "In your time zone: <t:1797098400:F> (<t:1797098400:R>)"
        },
        %{name: "Duration", value: "3 hours"},
        %{name: "Place", value: "The boathouse, north shore"},
        %{name: "Going (0)", value: "Nobody yet."},
        %{name: "Interested (2)", value: "<@80351110224678913>, <@80351110224678912>"},
        %{name: "Your status", value: "Interested"}
      ],
      footer: "Overview",
      controls: [
        %{label: "Dates", button_id: dates_button_id},
        %{label: "Withdraw", button_id: withdraw_button_id, style: :danger},
        %{label: "Refresh", button_id: refresh_button_id}
      ]
    }

    card = OverviewTab.card(view(%{roster: roster}))

    assert card == expected_card
  end

  # The attendees first, then those only Interested, each group in the
  # order its participants joined the event, as the roster gives it; the
  # viewer sees their own status in words.
  test "shows who is Going before who is Interested, each in the order they joined, and a Going viewer's status" do
    roster = [
      participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913", "interested"),
      participant(@viewer_person_id, @viewer_discord_user_id, "going"),
      participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11", "80351110224678914", "going")
    ]

    expected_fields = [
      %{name: "Going (2)", value: "<@80351110224678912>, <@80351110224678914>"},
      %{name: "Interested (1)", value: "<@80351110224678913>"},
      %{name: "Your status", value: "Going"}
    ]

    card = OverviewTab.card(view(%{participation_status: "going", roster: roster}))

    assert Enum.take(card.fields, -3) == expected_fields
  end

  # A call for interest's date is tentative, marked as the setup card and
  # the status card mark it, its values those of a fixed date.
  test "marks a call for interest's date and duration as tentative" do
    fixed = OverviewTab.card(view(%{}))

    expected_fields = [
      %{Enum.at(fixed.fields, 0) | name: "When (tentative)"},
      %{Enum.at(fixed.fields, 1) | name: "Duration (tentative)"}
    ]

    tentative = %{
      event()
      | status: "gauging_interest",
        mode: :call_for_interest,
        schedule: %{event().schedule | tentative: true}
    }

    card = OverviewTab.card(view(%{event: tentative}))

    assert Enum.take(card.fields, 2) == expected_fields
  end

  # Once one of its organizers set the date, a call for interest's date is
  # fixed for good, and the tab draws it as a fixed date's.
  test "draws the date of a call for interest whose date was set as a fixed date's, unmarked" do
    fixed = OverviewTab.card(view(%{}))
    date_set = %{event() | status: "scheduled", mode: :call_for_interest}

    card = OverviewTab.card(view(%{event: date_set}))

    assert Enum.take(card.fields, 2) == Enum.take(fixed.fields, 2)
  end

  # An event picking a date has no schedule: the tab shows its date poll
  # where it showed the date. Paris is on UTC+2 in June.
  test "shows the date poll of an event picking a date where it showed the date" do
    poll = %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "open",
      deadline_at: ~U[2099-06-10 16:00:00Z],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      bump_every_day: false,
      options: [
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd11",
          starts_at: ~U[2099-06-13 16:00:00Z],
          yes_count: 0,
          if_needed_count: 0
        },
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd12",
          starts_at: ~U[2099-06-14 16:00:00Z],
          yes_count: 0,
          if_needed_count: 0
        }
      ]
    }

    picking_a_date = %{
      event()
      | status: "picking_a_date",
        mode: :call_for_interest,
        schedule: nil,
        date_poll: poll
    }

    expected_fields = [
      %{
        name: "Date options (Europe/Paris, then your time zone)",
        value:
          "Sat 13 Jun 2099, 18:00 · <t:4085049600:f>\n" <>
            "Sun 14 Jun 2099, 18:00 · <t:4085136000:f>"
      },
      %{
        name: "Vote by",
        value:
          "Wed 10 Jun 2099, 18:00, Europe/Paris\n" <>
            "In your time zone: <t:4084790400:F> (<t:4084790400:R>)"
      },
      %{name: "Duration", value: "3 hours"}
    ]

    card = OverviewTab.card(view(%{event: picking_a_date}))

    assert Enum.take(card.fields, 3) == expected_fields
  end

  # A call for interest has no start yet, so nothing to show in either
  # zone, nor a duration.
  test "says an event with no schedule has no date yet" do
    expected_fields = [
      %{name: "When", value: "No date yet."},
      %{name: "Place", value: "The boathouse, north shore"},
      %{name: "Going (0)", value: "Nobody yet."},
      %{name: "Interested (1)", value: "<@#{@viewer_discord_user_id}>"},
      %{name: "Your status", value: "Interested"}
    ]

    card = OverviewTab.card(view(%{event: %{event() | mode: :call_for_interest, schedule: nil}}))

    assert card.fields == expected_fields
  end

  # An event has no place until its organizers set one, and Discord
  # refuses a field with an empty value.
  test "says an event with no place has none set yet" do
    expected_place_field = %{name: "Place", value: "No place set yet."}

    card = OverviewTab.card(view(%{event: %{event() | place: nil}}))

    assert Enum.find(card.fields, &(&1.name == "Place")) == expected_place_field
  end

  # The server keeps no blank place, but its column takes any text, and
  # Discord refuses a field whose value is empty once trimmed.
  for {label, place} <- [{"empty", ""}, {"whitespace-only", " \n\t "}] do
    test "says an event whose place is #{label} has none set yet" do
      expected_place_field = %{name: "Place", value: "No place set yet."}

      card = OverviewTab.card(view(%{event: %{event() | place: unquote(place)}}))

      assert Enum.find(card.fields, &(&1.name == "Place")) == expected_place_field
    end
  end

  # The roster starts when someone clicks Interested, and Discord refuses
  # a field with an empty value.
  test "says nobody is Interested yet when the roster is empty" do
    expected_interested_field = %{name: "Interested (0)", value: "Nobody yet."}

    card = OverviewTab.card(view(%{roster: []}))

    assert Enum.find(card.fields, &String.starts_with?(&1.name, "Interested")) ==
             expected_interested_field
  end

  # Interested is on the status card, so a member may open the view
  # before they click it.
  test "says a viewer with no participation is not on the roster yet" do
    expected_status_field = %{name: "Your status", value: "You are not on the roster yet."}

    card = OverviewTab.card(view(%{participation_status: nil, roster: []}))

    assert List.last(card.fields) == expected_status_field
  end

  # A Declined viewer is off the roster, which the groups list, so the tab
  # says in words that they answered Can't make it.
  test "says a Declined viewer can't make it" do
    expected_status_field = %{name: "Your status", value: "You can't make it."}

    card = OverviewTab.card(view(%{participation_status: "declined", roster: []}))

    assert List.last(card.fields) == expected_status_field
  end

  # A Withdrawn viewer is off the roster, which the groups list, so the
  # tab says in words that they withdrew, and how they come back: with
  # Interested on the status card, which the tab does not offer.
  test "says a Withdrawn viewer withdrew and that Interested on the status card brings them back" do
    expected_status_field = %{
      name: "Your status",
      value: "You withdrew. Click Interested on the event's status card to come back."
    }

    card = OverviewTab.card(view(%{participation_status: "withdrawn", roster: []}))

    assert List.last(card.fields) == expected_status_field
  end

  # A web-only Person has no Discord account to mention.
  test "names a participant with no Discord account by their display name" do
    roster = [
      %RosterParticipant{
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
        display_name: "Bea",
        discord_user_id: nil,
        status: "interested"
      }
    ]

    expected_interested_field = %{name: "Interested (1)", value: "Bea"}

    card = OverviewTab.card(view(%{roster: roster}))

    assert Enum.find(card.fields, &String.starts_with?(&1.name, "Interested")) ==
             expected_interested_field
  end

  # Discord takes 1024 characters in a field's value, and a mention cut in
  # the middle would show as broken markup: 22 characters each with their
  # separator, so 46 fit with what says how many more there are.
  test "lists the participants that fit whole in the 1024 characters Discord takes in a field, then how many more" do
    total = 60
    shown = 46

    roster =
      for n <- 1..total do
        participant(
          "01937f2c-6a1b-7c3d-8e4f-#{String.pad_leading("#{n}", 12, "0")}",
          "#{80_351_110_224_678_900 + n}",
          "interested"
        )
      end

    expected_value =
      roster
      |> Enum.take(shown)
      |> Enum.map_join(", ", &"<@#{&1.discord_user_id}>")
      |> Kernel.<>(" and #{total - shown} more")

    card = OverviewTab.card(view(%{roster: roster}))

    assert Enum.find(card.fields, &String.starts_with?(&1.name, "Interested")) ==
             %{name: "Interested (#{total})", value: expected_value}
  end

  # Nothing bounds a place yet, and Discord takes 1024 characters in a
  # field's value.
  test "cuts a place longer than Discord takes in a field to its start and an ellipsis, 1024 characters" do
    place = String.duplicate("a", 2000)
    expected_place_field = %{name: "Place", value: String.duplicate("a", 1023) <> "…"}

    card = OverviewTab.card(view(%{event: %{event() | place: place}}))

    assert Enum.find(card.fields, &(&1.name == "Place")) == expected_place_field
  end

  # Discord refuses a message whose embed holds more than 6000 characters
  # in its title, field names and values, and footer. With both roster
  # groups at the 1024 characters a field takes, and the title and the
  # place cut to theirs, the tab still fits.
  test "stays within the 6000 characters Discord takes in an embed with every part at its longest" do
    max_embed = 6000

    roster =
      for {status, number} <- Enum.zip(Stream.cycle(["going", "interested"]), 1..198) do
        %RosterParticipant{
          person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
          display_name: String.duplicate("e\u0301", 32) <> Integer.to_string(number),
          discord_user_id: nil,
          status: status
        }
      end

    event = %{
      event()
      | title: String.duplicate("e\u0301\u0302\u0303", 100),
        place: String.duplicate("a", 2000)
    }

    card = OverviewTab.card(view(%{event: event, participation_status: "going", roster: roster}))

    parts = [card.title, card.footer] ++ Enum.flat_map(card.fields, &[&1.name, &1.value])

    assert Enum.sum_by(parts, &length(String.to_charlist(&1))) <= max_embed
  end

  # The tab is a private card, a snapshot, so it offers Refresh, which
  # reads the view again and redraws it in place, on every status: a
  # cancelled event's view is still readable. The custom ID is posted on
  # the tab and kept by Discord, so this pins it. The viewer is not on the
  # roster, so Refresh is all there is.
  for status <-
        ~w(draft gauging_interest picking_a_date scheduled took_place settling_up done cancelled) do
    test "offers Dates and Refresh, refresh_event_view:<event_id>, while the event is #{status}" do
      {:ok, refresh_button_id} = ButtonId.decode("refresh_event_view:#{@event_id}")
      expected_controls = [dates_control(), %{label: "Refresh", button_id: refresh_button_id}]

      card =
        OverviewTab.card(
          view(%{
            event: %{event() | status: unquote(status)},
            participation_status: nil,
            roster: []
          })
        )

      assert card.controls == expected_controls
    end
  end

  # A participant on the roster withdraws from the tab: the click leaves
  # the roster, tells the organizers, and redraws the tab in place. The
  # custom ID is posted on the tab and kept by Discord, so this pins it.
  # The notice in the event post is public and is not taken back, so the
  # button is in the danger style.
  for viewer_status <- ~w(interested going),
      event_status <- ~w(gauging_interest picking_a_date scheduled) do
    test "offers Withdraw, withdraw:<event_id>, between Dates and Refresh, to a viewer #{viewer_status} while the event is #{event_status}" do
      {:ok, withdraw_button_id} = ButtonId.decode("withdraw:#{@event_id}")
      {:ok, refresh_button_id} = ButtonId.decode("refresh_event_view:#{@event_id}")

      expected_controls = [
        dates_control(),
        %{label: "Withdraw", button_id: withdraw_button_id, style: :danger},
        %{label: "Refresh", button_id: refresh_button_id}
      ]

      card =
        OverviewTab.card(
          view(%{
            event: %{event() | status: unquote(event_status)},
            participation_status: unquote(viewer_status),
            roster: [
              participant(@viewer_person_id, @viewer_discord_user_id, unquote(viewer_status))
            ]
          })
        )

      assert card.controls == expected_controls
    end
  end

  # An event that took place, is settling up, done or cancelled takes no
  # more withdrawals, which the server would refuse: the tab offers none,
  # Refresh alone. A tab drawn before can still be clicked, which the
  # server refuses.
  for status <- ~w(took_place settling_up done cancelled) do
    test "offers no Withdraw to a viewer on the roster while the event is #{status}" do
      {:ok, refresh_button_id} = ButtonId.decode("refresh_event_view:#{@event_id}")
      expected_controls = [dates_control(), %{label: "Refresh", button_id: refresh_button_id}]

      card = OverviewTab.card(view(%{event: %{event() | status: unquote(status)}}))

      assert card.controls == expected_controls
    end
  end

  # The setup card is an ephemeral message, gone once dismissed or once
  # Discord reloads, and an organizer may not be the one who drafted the
  # event: the tab draws the card for any of them, on every status a
  # published event has, a cancelled or done one's card included. The
  # custom ID is posted on the tab and kept by Discord, so this pins it.
  for status <-
        ~w(gauging_interest picking_a_date scheduled took_place settling_up done cancelled) do
    test "offers an organizer Setup card, open_setup_card:<event_id>, between Dates and Refresh, while the event is #{status}" do
      {:ok, setup_card_button_id} = ButtonId.decode("open_setup_card:#{@event_id}")
      {:ok, refresh_button_id} = ButtonId.decode("refresh_event_view:#{@event_id}")
      drafter = organizer(@other_organizer_person_id)

      expected_controls = [
        dates_control(),
        %{label: "Setup card", button_id: setup_card_button_id},
        %{label: "Refresh", button_id: refresh_button_id}
      ]

      published = %{
        event()
        | status: unquote(status),
          forum_post: forum_post(),
          organizers: [drafter, organizer(@viewer_person_id)]
      }

      card =
        OverviewTab.card(view(%{event: published, participation_status: nil, roster: []}))

      assert card.controls == expected_controls
    end
  end

  # An organizer may be on the roster too.
  test "offers an organizer Interested in the event Dates, Setup card, Withdraw and Refresh, in this order" do
    published = %{
      event()
      | forum_post: forum_post(),
        organizers: [organizer(@viewer_person_id)]
    }

    card = OverviewTab.card(view(%{event: published}))

    assert Enum.map(card.controls, & &1.label) == ["Dates", "Setup card", "Withdraw", "Refresh"]
  end

  # Only the event's organizers act on it, so nobody else is offered its
  # setup card, a participant included.
  test "offers no Setup card to a viewer who does not organize the event" do
    organized_by_another = %{
      event()
      | forum_post: forum_post(),
        organizers: [organizer(@other_organizer_person_id)]
    }

    card = OverviewTab.card(view(%{event: organized_by_another}))

    assert Enum.map(card.controls, & &1.label) == ["Dates", "Withdraw", "Refresh"]
  end

  # The event list and /event view open an organizer's own drafts on this
  # tab too, the only way back to the card that publishes them. A draft
  # cancelled before it was published has no forum post reference either.
  for status <- ~w(draft cancelled) do
    test "offers an organizer Setup card while the event, never published, is #{status}" do
      never_published = %{
        event()
        | status: unquote(status),
          forum_post: nil,
          organizers: [organizer(@viewer_person_id)]
      }

      card =
        OverviewTab.card(view(%{event: never_published, participation_status: nil, roster: []}))

      assert Enum.map(card.controls, & &1.label) == ["Dates", "Setup card", "Refresh"]
    end
  end

  # Dates, show_dates_tab:<event_id>, on every status: the Dates tab says
  # when no poll was opened. The custom ID is posted on the tab and kept
  # by Discord, so this pins it.
  defp dates_control do
    {:ok, button_id} = ButtonId.decode("show_dates_tab:#{@event_id}")
    %{label: "Dates", button_id: button_id}
  end

  defp organizer(person_id),
    do: %EventOrganizer{
      person_id: person_id,
      display_name: "Ada",
      discord_user_id: @viewer_discord_user_id
    }

  defp forum_post,
    do: %EventForumPost{
      forum_channel_id: "1578694137836732426",
      post_id: "1578694137836750001"
    }

  defp participant(person_id, discord_user_id, status) do
    %RosterParticipant{
      person_id: person_id,
      display_name: "Ada",
      discord_user_id: discord_user_id,
      status: status
    }
  end

  defp view(changes) do
    struct!(
      %PersonalEventView{
        person_id: @viewer_person_id,
        event: event(),
        participation_status: "interested",
        roster: [participant(@viewer_person_id, @viewer_discord_user_id, "interested")]
      },
      changes
    )
  end

  defp event do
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
      place: "The boathouse, north shore",
      discord_server_id: "1100000000000000001"
    }
  end
end
