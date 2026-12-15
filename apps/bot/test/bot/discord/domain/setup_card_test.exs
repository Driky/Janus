defmodule Bot.Discord.Domain.SetupCardTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.SetupCard

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"

  # Before the events of these tests start, so a draft's card offers
  # Publish.
  @drawn_at ~U[2026-12-08 12:00:00Z]

  # Paris is on UTC+1 in December. The start shows twice: in the event's
  # zone, and in the viewer's, which Discord writes from the markup, so an
  # organizer who typed the wrong zone sees the two disagree.
  test "shows a draft's title, description, time in its zone and in the viewer's, and duration" do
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
        %{name: "Where", value: "No place set yet."}
      ],
      footer: "Draft: only its organizers see it until it is published."
    }

    card = SetupCard.card(event(), @drawn_at)

    assert Map.take(card, [:title, :description, :fields, :footer]) == expected_card
  end

  # The organizer is told, in the card's tone, that the event's updates
  # are paused while a problem is fixed, and that nothing they do is lost.
  test "says a frozen event's updates are paused at the top of its description" do
    expected_description =
      "Updates to this event are paused while a problem is fixed. Nothing you do is lost." <>
        "\n\nBring something to share."

    card = SetupCard.card(event(%{frozen: true}), @drawn_at)

    assert card.description == expected_description
  end

  # An embed's description cannot be empty, and an empty one would read as
  # if something failed to load.
  for {label, description} <- [{"none", ""}, {"only whitespace", "  \n "}] do
    test "says a draft has no description when it has #{label}" do
      expected_description = "No description yet."

      card = SetupCard.card(event(%{description: unquote(description)}), @drawn_at)

      assert card.description == expected_description
    end
  end

  # Discord takes at most 256 characters in an embed's title, and the
  # server's 100 graphemes can be more: four characters each here.
  test "cuts the card's title to the 256 characters Discord takes, ending it with an ellipsis" do
    grapheme = "e\u0301\u0302\u0303"
    title = String.duplicate(grapheme, 100)
    expected_title = String.duplicate(grapheme, 63) <> "\u2026"

    assert SetupCard.card(event(%{title: title}), @drawn_at).title == expected_title
  end

  # The server's 4000 graphemes can be more than the 4096 characters
  # Discord takes in an embed's description.
  test "cuts a description longer than Discord takes to 4096 characters, ending it with an ellipsis" do
    accented = "e\u0301"
    description = String.duplicate(accented, 4000)
    expected_description = String.duplicate(accented, 2047) <> "\u2026"

    assert SetupCard.card(event(%{description: description}), @drawn_at).description ==
             expected_description
  end

  # Discord refuses a message whose embed holds more than 6000 characters
  # in its title, description, field names and values, and footer, and the
  # organizer would lose every button with it. The description, the longest
  # part, is the one that gives way.
  for {label, status, date} <- [
        {"a draft with a date", "draft", :schedule},
        {"a draft with no date", "draft", :none},
        {"an event gauging interest", "gauging_interest", :schedule},
        {"an event gauging interest with no date", "gauging_interest", :none},
        {"an event picking a date, its poll open", "picking_a_date", {:poll, "open", false}},
        {"an event picking a date, its poll open with auto-accept on", "picking_a_date",
         {:poll, "open", true}},
        {"an event picking a date, its poll closed", "picking_a_date", {:poll, "closed", false}},
        {"a scheduled event", "scheduled", :schedule},
        {"an event that took place", "took_place", :schedule},
        {"an event settling up", "settling_up", :schedule},
        {"a done event", "done", :schedule},
        {"a cancelled event", "cancelled", :schedule},
        {"an event cancelled while picking a date, its poll closed", "cancelled",
         {:poll, "closed", true}}
      ] do
    test "stays within the 6000 characters Discord takes in an embed with every part at its longest, for #{label}" do
      max_embed = 6000

      card =
        SetupCard.card(longest_event(unquote(status), unquote(Macro.escape(date))), @drawn_at)

      parts =
        [card.title, card.description, card.footer] ++
          Enum.flat_map(card.fields, &[&1.name, &1.value])

      assert {Enum.sum_by(parts, &DiscordText.character_count/1) <= max_embed,
              String.ends_with?(card.description, "\u2026")} == {true, true}
    end
  end

  # Discord refuses a field whose value is empty once trimmed, so a blank
  # place reads as none, as on the Overview tab.
  for {label, place, expected_value} <- [
        {"its place", "The boathouse, north shore", "The boathouse, north shore"},
        {"that no place is set yet, with none", nil, "No place set yet."},
        {"that no place is set yet, with a blank one", " \n ", "No place set yet."}
      ] do
    test "shows #{label} in a field named Where, after its duration" do
      expected_names = ["When", "Duration", "Where"]
      expected_value = unquote(expected_value)

      card = SetupCard.card(event(%{place: unquote(place)}), @drawn_at)

      assert {Enum.map(card.fields, & &1.name), List.last(card.fields).value} ==
               {expected_names, expected_value}
    end
  end

  # A call for interest's date is tentative: the card shows it as a fixed
  # date's, its fields marked tentative, as the status card and the
  # Overview tab mark them.
  test "marks a call for interest's date and duration as tentative" do
    expected_fields = [
      %{
        name: "When (tentative)",
        value:
          "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris\n" <>
            "In your time zone: <t:1797098400:F> (<t:1797098400:R>)"
      },
      %{name: "Duration (tentative)", value: "3 hours"},
      %{name: "Where", value: "No place set yet."}
    ]

    tentative = %{event().schedule | tentative: true}

    card =
      SetupCard.card(event(%{mode: :call_for_interest, schedule: tentative}), @drawn_at)

    assert card.fields == expected_fields
  end

  # Once one of its organizers set the date, a call for interest's date is
  # fixed for good, and the card draws it as a fixed date's.
  test "draws the date of a call for interest whose date was set as a fixed date's, unmarked" do
    fixed = SetupCard.card(event(%{status: "scheduled"}), @drawn_at)
    date_set = event(%{status: "scheduled", mode: :call_for_interest})

    card = SetupCard.card(date_set, @drawn_at)

    assert Enum.take(card.fields, 2) == Enum.take(fixed.fields, 2)
  end

  # A call for interest has no date yet, so nothing to write in either
  # zone, nor a duration: the card says what it is instead.
  test "says an event with no schedule is a call for interest, with no date yet" do
    expected_fields = [
      %{name: "When", value: "No date yet: a call for interest, to see who would come."},
      %{name: "Where", value: "No place set yet."}
    ]

    card = SetupCard.card(event(%{mode: :call_for_interest, schedule: nil}), @drawn_at)

    assert card.fields == expected_fields
  end

  # A draft's card has Publish, then Refresh, every private card having a
  # Refresh button, since it is a snapshot. Their custom IDs carry the
  # event, so they work after a restart; the custom IDs already posted
  # keep them, so this pins them.
  test "has Publish, publish_event:<event_id>, and Refresh, refresh_setup_card:<event_id>, while the event is a draft" do
    expected_controls = [
      {"Publish", "publish_event:#{@event_id}"},
      {"Refresh", "refresh_setup_card:#{@event_id}"},
      {"Set place", "set_place:#{@event_id}"},
      {"Cancel event", "cancel_event:#{@event_id}"}
    ]

    controls =
      for control <- SetupCard.card(event(), @drawn_at).controls,
          do: {control.label, ButtonId.encode(control.button_id)}

    assert controls == expected_controls
  end

  # A draft whose start has passed cannot be published, by the server's
  # rule: a start before the current instant has passed, one at it has
  # not. Its card offers to draft it again instead of a Publish that could
  # only be refused. The custom IDs already posted keep their action, so
  # this pins it.
  for {label, drawn_at, expected_label, expected_action} <- [
        {"a second before the card is drawn", ~U[2026-12-12 18:00:01Z], "Draft again",
         "draft_again"},
        {"when the card is drawn", ~U[2026-12-12 18:00:00Z], "Publish", "publish_event"}
      ] do
    test "has #{expected_label} and Refresh for a draft that starts #{label}" do
      expected_controls = [
        {unquote(expected_label), "#{unquote(expected_action)}:#{@event_id}"},
        {"Refresh", "refresh_setup_card:#{@event_id}"},
        {"Set place", "set_place:#{@event_id}"},
        {"Cancel event", "cancel_event:#{@event_id}"}
      ]

      controls =
        for control <- SetupCard.card(event(), unquote(Macro.escape(drawn_at))).controls,
            do: {control.label, ButtonId.encode(control.button_id)}

      assert controls == expected_controls
    end
  end

  # A call for interest's tentative start passes as a fixed date's does:
  # the server refuses to publish it, so its card offers Draft again too,
  # which opens the Call for interest form.
  test "has Draft again and Refresh for a call for interest whose tentative start has passed" do
    expected_controls = [
      {"Draft again", "draft_again:#{@event_id}"},
      {"Refresh", "refresh_setup_card:#{@event_id}"},
      {"Set place", "set_place:#{@event_id}"},
      {"Cancel event", "cancel_event:#{@event_id}"}
    ]

    controls =
      for control <-
            SetupCard.card(event(%{mode: :call_for_interest}), ~U[2026-12-12 18:00:01Z]).controls,
          do: {control.label, ButtonId.encode(control.button_id)}

    assert controls == expected_controls
  end

  # A call for interest with no date has no start to pass: its card
  # offers Publish however late it is drawn, never Draft again.
  test "has Publish and Refresh for a draft with no schedule, however late it is drawn" do
    long_after_any_start = ~U[2099-01-01 00:00:00Z]

    expected_controls = [
      {"Publish", "publish_event:#{@event_id}"},
      {"Refresh", "refresh_setup_card:#{@event_id}"},
      {"Set place", "set_place:#{@event_id}"},
      {"Cancel event", "cancel_event:#{@event_id}"}
    ]

    controls =
      for control <-
            SetupCard.card(
              event(%{mode: :call_for_interest, schedule: nil}),
              long_after_any_start
            ).controls,
          do: {control.label, ButtonId.encode(control.button_id)}

    assert controls == expected_controls
  end

  # The server's scheduler marks a scheduled event as took place once its
  # end has passed; a Refresh of the card then says so, and offers no
  # Cancel event (see above).
  test "says in its footer that an event the scheduler marked took place" do
    expected_footer = "Status: took place."

    card = SetupCard.card(event(%{status: "took_place"}), @drawn_at)

    assert card.footer == expected_footer
  end

  # Once a call for interest is published, the card still on screen says
  # its status in words.
  test "says a published call for interest is gauging interest" do
    expected_footer = "Status: gauging interest."

    card =
      SetupCard.card(
        event(%{status: "gauging_interest", mode: :call_for_interest, schedule: nil}),
        @drawn_at
      )

    assert card.footer == expected_footer
  end

  # Once published, there is nothing to publish; before it took place, it
  # can still be cancelled. A scheduled event's date moves by Reschedule,
  # where Set date is for an event whose date is not set yet, the bigger
  # decision first. The custom IDs already posted keep their action, so
  # this pins reschedule:<event_id>.
  test "has Refresh, Reschedule, reschedule:<event_id>, Set place and Cancel event while the event is scheduled" do
    expected_controls = [
      {"Refresh", "refresh_setup_card:#{@event_id}"},
      {"Reschedule", "reschedule:#{@event_id}"},
      {"Set place", "set_place:#{@event_id}"},
      {"Cancel event", "cancel_event:#{@event_id}"}
    ]

    controls =
      for control <- SetupCard.card(event(%{status: "scheduled"}), @drawn_at).controls,
          do: {control.label, ButtonId.encode(control.button_id)}

    assert controls == expected_controls
  end

  # Cancelled, or past Took place: nothing to publish, nor to cancel.
  for status <- ["cancelled", "took_place", "settling_up", "done"] do
    test "has only Refresh once the event is #{status}" do
      expected_controls = [{"Refresh", "refresh_setup_card:#{@event_id}"}]

      controls =
        for control <- SetupCard.card(event(%{status: unquote(status)}), @drawn_at).controls,
            do: {control.label, ButtonId.encode(control.button_id)}

      assert controls == expected_controls
    end
  end

  # Cancelled is reachable from any status before Took place, a draft
  # included. The custom IDs already posted keep their action, so this
  # pins it.
  for status <- ["draft", "gauging_interest", "picking_a_date", "scheduled"] do
    test "has Cancel event, cancel_event:<event_id>, last for an event that is #{status}" do
      expected_control = {"Cancel event", "cancel_event:#{@event_id}"}

      control =
        SetupCard.card(event(%{status: unquote(status)}), @drawn_at).controls |> List.last()

      assert {control.label, ButtonId.encode(control.button_id)} == expected_control
    end
  end

  # The place can be set, changed or cleared on every status before Took
  # place but Cancelled, as the server's rule has it. The custom IDs
  # already posted keep their action, so this pins it.
  for status <- ["draft", "gauging_interest", "picking_a_date", "scheduled"] do
    test "has Set place, set_place:<event_id>, right before Cancel event for an event that is #{status}" do
      expected_controls = [
        {"Set place", "set_place:#{@event_id}"},
        {"Cancel event", "cancel_event:#{@event_id}"}
      ]

      controls =
        for control <- SetupCard.card(event(%{status: unquote(status)}), @drawn_at).controls,
            do: {control.label, ButtonId.encode(control.button_id)}

      assert Enum.take(controls, -2) == expected_controls
    end
  end

  # The date is set, fixed for good, on a published event whose date is
  # not fixed yet, as the server's rule has it: before Set place, the date
  # being the bigger decision, and before Cancel event, kept last. A date
  # poll is opened on an event gauging interest, the other way to its
  # date, so Open date poll follows Set date there. An event picking a date
  # has its poll already, one of whose date options Pick date fixes, its
  # poll open or closed. Close poll closes it early, offered only while it
  # is open, and tied to the poll it was drawn for, so a card left behind
  # never closes a poll opened since. Once the poll is closed, Open date
  # poll takes Close poll's place: the group votes again on other dates.
  # The custom IDs already posted keep their action, so this pins them.
  for {status, poll_status, date_controls} <- [
        {"gauging_interest", nil,
         [
           {"Set date", "set_date:#{@event_id}"},
           {"Open date poll", "open_date_poll:#{@event_id}"}
         ]},
        {"picking_a_date", "open",
         [
           {"Set date", "set_date:#{@event_id}"},
           {"Pick date", "pick_date:#{@event_id}"},
           {"Close poll", "close_date_poll:#{@event_id}:#{@date_poll_id}"}
         ]},
        {"picking_a_date", "closed",
         [
           {"Set date", "set_date:#{@event_id}"},
           {"Pick date", "pick_date:#{@event_id}"},
           {"Open date poll", "open_date_poll:#{@event_id}"}
         ]}
      ] do
    test "has #{Enum.map_join(date_controls, " then ", &elem(&1, 0))} after Refresh and before Set place for an event that is #{status}#{poll_status && ", its poll #{poll_status}"}" do
      date_poll = if unquote(poll_status), do: date_poll(unquote(poll_status))

      expected_controls =
        [{"Refresh", "refresh_setup_card:#{@event_id}"}] ++
          unquote(date_controls) ++
          [
            {"Set place", "set_place:#{@event_id}"},
            {"Cancel event", "cancel_event:#{@event_id}"}
          ]

      controls =
        for control <-
              SetupCard.card(
                event(%{
                  status: unquote(status),
                  mode: :call_for_interest,
                  date_poll: date_poll
                }),
                @drawn_at
              ).controls,
            do: {control.label, ButtonId.encode(control.button_id)}

      assert controls == expected_controls
    end
  end

  # An event picking a date has no schedule: its organizer sees its date
  # poll where the card showed the date. Paris is on UTC+2 in June.
  test "shows the date poll of an event picking a date where it showed the date" do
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

    card =
      SetupCard.card(
        event(%{
          status: "picking_a_date",
          mode: :call_for_interest,
          schedule: nil,
          date_poll: date_poll("open")
        }),
        @drawn_at
      )

    assert Enum.take(card.fields, 3) == expected_fields
  end

  # A date option whose start has passed can no longer be picked. Once
  # every one has, Pick date offers none, so the card says what the
  # organizers can do instead, with the buttons it has. The poll's last
  # option starts on 14 June at 16:00 UTC, and has not passed at its start.
  for {label, now, expected_value} <- [
        {"that the organizers pick the date while one is still ahead", ~U[2099-06-14 16:00:00Z],
         "Closed: the organizers pick the date."},
        {"what to do instead of picking once every one has passed", ~U[2099-06-14 16:00:01Z],
         "Closed: the start of every date option has passed, so none can be picked. Open a new " <>
           "date poll, or use Set date."}
      ] do
    test "says under the date options of a closed poll #{label}" do
      picking =
        event(%{
          status: "picking_a_date",
          mode: :call_for_interest,
          schedule: nil,
          date_poll: date_poll("closed")
        })

      card = SetupCard.card(picking, unquote(Macro.escape(now)))

      assert Enum.at(card.fields, 1) == %{name: "Date poll", value: unquote(expected_value)}
    end
  end

  test "says after the deadline of an open poll with auto-accept on that the leading date is chosen automatically then" do
    expected_field = %{
      name: "At the deadline",
      value:
        "The leading date is chosen automatically. On a tie, or if nobody is available, " <>
          "the organizers pick the date."
    }

    card =
      SetupCard.card(
        event(%{
          status: "picking_a_date",
          mode: :call_for_interest,
          schedule: nil,
          date_poll: %{date_poll("open") | auto_accept: true}
        }),
        @drawn_at
      )

    assert Enum.at(card.fields, 2) == expected_field
  end

  # Cancelling is public and cannot be undone: the button says so by its
  # colour, as Discord draws a danger button.
  test "draws Cancel event as a danger button" do
    control = SetupCard.card(event(), @drawn_at).controls |> List.last()

    assert control.style == :danger
  end

  # Where the event is posted, as a channel mention Discord shows as the
  # post's title and links to.
  test "names the forum post of a published event once the server has its ID" do
    forum_post = %EventForumPost{
      forum_channel_id: "1578694137836732426",
      post_id: "1578694137836732500"
    }

    expected_field = %{name: "Forum post", value: "<#1578694137836732500>"}

    card = SetupCard.card(event(%{status: "scheduled", forum_post: forum_post}), @drawn_at)

    assert List.last(card.fields) == expected_field
  end

  # The bot creates the post from the stream once the event is published;
  # until the server has its ID, the card says it is coming.
  test "says the forum post of a published event is on its way until the server has its ID" do
    forum_post = %EventForumPost{forum_channel_id: "1578694137836732426", post_id: nil}

    expected_field = %{
      name: "Forum post",
      value: "On its way to <#1578694137836732426>. Refresh this card to see it."
    }

    card = SetupCard.card(event(%{status: "scheduled", forum_post: forum_post}), @drawn_at)

    assert List.last(card.fields) == expected_field
  end

  # The event took place before any draw created its post: Took place has
  # no tag, and a locked forum requires one on every post, so no draw can
  # ever create it, and the card does not promise one.
  test "says a took place event with no forum post gets none until it is done" do
    forum_post = %EventForumPost{forum_channel_id: "1578694137836732426", post_id: nil}

    expected_field = %{
      name: "Forum post",
      value:
        "None yet. The event took place before its post could be created: it gets one, " <>
          "closed and locked, once it is done."
    }

    card = SetupCard.card(event(%{status: "took_place", forum_post: forum_post}), @drawn_at)

    assert List.last(card.fields) == expected_field
  end

  # Cancelling a published event is public and cannot be undone, so a
  # click on Cancel event asks first, privately. The custom IDs already
  # posted keep their actions, so this pins them.
  test "asks the organizer to confirm the cancel of the event, naming it, with Yes, cancel it and Keep it" do
    forum_post = %EventForumPost{
      forum_channel_id: "1578694137836732426",
      post_id: "1578694137836732500"
    }

    expected_confirmation = %{
      content:
        "Cancel Picnic by the lake? Everyone will see it is off, and this cannot be undone.",
      controls: [
        {"Yes, cancel it", "confirm_cancel_event:#{@event_id}", :danger},
        {"Keep it", "keep_event:#{@event_id}", nil}
      ]
    }

    confirmation =
      SetupCard.cancel_confirmation(event(%{status: "scheduled", forum_post: forum_post}))

    assert %{
             confirmation
             | controls:
                 for(
                   control <- confirmation.controls,
                   do: {control.label, ButtonId.encode(control.button_id), control[:style]}
                 )
           } == expected_confirmation
  end

  # The confirmation is message content, which Discord reads as markdown:
  # a title with markup characters shows them as typed, not as bold,
  # code or italics.
  test "names the event in the confirmation with its title's markdown escaped" do
    title = "**Big** `night` _out_"

    expected_content =
      "Cancel \\*\\*Big\\*\\* \\`night\\` \\_out\\_? " <>
        "Everyone will see it is off, and this cannot be undone."

    forum_post = %EventForumPost{
      forum_channel_id: "1578694137836732426",
      post_id: "1578694137836732500"
    }

    confirmation =
      SetupCard.cancel_confirmation(
        event(%{title: title, status: "scheduled", forum_post: forum_post})
      )

    assert confirmation.content == expected_content
  end

  # A draft is private to its organizers: cancelled, it is kept, as
  # cancelled, and stays private to them, so the confirmation does not say
  # everyone will see it.
  test "asks to confirm the cancel of a draft, saying it becomes cancelled and nobody but its organizers ever sees it" do
    expected_content =
      "Cancel Picnic by the lake? It is a draft: it becomes cancelled, " <>
        "nobody but its organizers ever sees it, and this cannot be undone."

    assert SetupCard.cancel_confirmation(event()).content == expected_content
  end

  # The organizer consents to cancel a private draft: Yes, cancel it
  # carries an action of its own, which cancels it only while it is still
  # a draft, never publicly once it was published since. The custom IDs
  # posted keep their actions, so this pins them.
  test "confirms the cancel of a draft with Yes, cancel it, confirm_cancel_draft:<event_id>, and Keep it" do
    expected_controls = [
      {"Yes, cancel it", "confirm_cancel_draft:#{@event_id}", :danger},
      {"Keep it", "keep_event:#{@event_id}", nil}
    ]

    confirmation = SetupCard.cancel_confirmation(event())

    assert for(
             control <- confirmation.controls,
             do: {control.label, ButtonId.encode(control.button_id), control[:style]}
           ) == expected_controls
  end

  # The end of every answer that sends an organizer to the card from another
  # message, after which the card may be gone. A draft, or an event whose
  # post is not recorded yet, has no post to click Details on.
  test "says how to open the card again" do
    assert SetupCard.open_again() ==
             "If the card is gone, click Details on the event's post, or use /event view, then " <>
               "Setup card, to open it again."
  end

  # The confirmation becomes the answer: the setup card is another message,
  # which the organizer refreshes to see the event as it is now.
  test "says the event is cancelled, naming it" do
    forum_post = %EventForumPost{
      forum_channel_id: "1578694137836732426",
      post_id: "1578694137836732500"
    }

    expected =
      "Picnic by the lake is cancelled: everyone will see it is off. " <>
        "Refresh the setup card to see it. " <> SetupCard.open_again()

    assert SetupCard.cancelled(event(%{status: "cancelled", forum_post: forum_post})) == expected
  end

  # The answer is message content, which Discord reads as markdown, and
  # the title starts its line: a title with markup characters shows them
  # as typed, not as a heading or bold.
  test "names the cancelled event with its title's markdown escaped" do
    title = "# **Big** night"

    expected =
      "\\# \\*\\*Big\\*\\* night is cancelled: everyone will see it is off. " <>
        "Refresh the setup card to see it. " <> SetupCard.open_again()

    forum_post = %EventForumPost{
      forum_channel_id: "1578694137836732426",
      post_id: "1578694137836732500"
    }

    cancelled = event(%{title: title, status: "cancelled", forum_post: forum_post})

    assert SetupCard.cancelled(cancelled) == expected
  end

  # A draft cancelled before it was published keeps no forum post
  # reference, and stays private to its organizers, who can still open its
  # card again.
  test "says a draft is cancelled and seen by nobody but its organizers" do
    expected =
      "Picnic by the lake is cancelled: it was a draft, and nobody but its organizers " <>
        "ever sees it. Refresh the setup card to see it. " <> SetupCard.open_again()

    assert SetupCard.cancelled(event(%{status: "cancelled"})) == expected
  end

  test "says nothing changed when the organizer keeps the event" do
    assert SetupCard.kept(event()) == "Nothing changed: the event is not cancelled."
  end

  # What the member is told, privately, when Yes, cancel it did not cancel.
  for {reason, expected} <- [
        {:not_an_organizer, "Could not cancel this event: only its organizers can cancel it."},
        {:already_took_place,
         "Could not cancel this event: it already took place, and only an event that has not can be cancelled."},
        {:unavailable,
         "Could not cancel this event: the server could not be reached or failed. Try again in a moment."},
        {:rejected,
         "Could not cancel this event: the server refused. Ask whoever runs the bot, whose log says why."},
        {:crashed,
         "Could not cancel this event: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot."}
      ] do
    test "says why the event was not cancelled: #{reason}" do
      assert SetupCard.cancel_failure(unquote(reason)) == unquote(expected)
    end
  end

  # What the member is told, privately, when Publish did not publish; the
  # card stays as it was.
  for {reason, expected} <- [
        {:no_forum_channel,
         "Could not publish this event: this Discord server has no forum for events yet. A Discord server admin must run /setup first, then click Publish again."},
        {:start_passed,
         "Could not publish this event: its start has passed. A draft's start cannot be changed yet: draft it again with a later start, from the Draft again button below, which opens this draft's form, a fixed date's or a call for interest's, filled in from it. If it is a call for interest, its form also drafts it with no date: leave the start and duration empty."},
        {:unavailable,
         "Could not publish this event: the server could not be reached or failed. Try again in a moment."},
        {:rejected,
         "Could not publish this event: the server refused. Ask whoever runs the bot, whose log says why."},
        {:crashed,
         "Could not publish this event: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot."}
      ] do
    test "says why the event was not published: #{reason}" do
      assert SetupCard.publish_failure(unquote(reason)) == unquote(expected)
    end
  end

  # What the member is told, privately, when the Draft again button could
  # not read the draft to prefill the form, so no form opened: an outage
  # passes, a refusal is for whoever runs the bot, whose log says why, and
  # a fault of the bot's own may not recur.
  for {reason, expected} <- [
        {:unavailable,
         "Could not open the form to draft this event again: the server could not be reached or failed. Try again in a moment."},
        {:rejected,
         "Could not open the form to draft this event again: the server refused. Ask whoever runs the bot, whose log says why."},
        {:crashed,
         "Could not open the form to draft this event again: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot."}
      ] do
    test "says why the form to draft again could not be opened: #{reason}" do
      assert SetupCard.draft_again_failure(unquote(reason)) == unquote(expected)
    end
  end

  # A frozen event with `status` and `date`, each of its texts as long as
  # the server takes it, on its way to its post.
  defp longest_event(status, date) do
    event(
      Map.merge(longest_date(date), %{
        title: String.duplicate("e\u0301\u0302\u0303", 100),
        description: String.duplicate("e\u0301", 4000),
        place: String.duplicate("e\u0301", 1024),
        status: status,
        mode: :call_for_interest,
        frozen: true,
        forum_post: %EventForumPost{forum_channel_id: "1578694137836732426", post_id: nil}
      })
    )
  end

  @longest_zone "America/Argentina/ComodRivadavia"

  defp longest_date(:none), do: %{schedule: nil}

  defp longest_date(:schedule),
    do: %{
      schedule: %EventSchedule{
        starts_at: ~U[2026-12-12 18:00:00Z],
        ends_at: ~U[2027-01-11 17:59:00Z],
        time_zone: @longest_zone,
        duration_minutes: 43_199,
        tentative: true
      }
    }

  # The most date options a poll holds.
  defp longest_date({:poll, status, auto_accept}) do
    options =
      for day <- 1..25 do
        %{
          option_id: "0193f1a2-7b3c-7def-8123-4567890000#{10 + day}",
          starts_at: DateTime.new!(Date.new!(2099, 6, day), ~T[16:00:00]),
          yes_count: 9_999,
          if_needed_count: 9_999
        }
      end

    poll = %{
      date_poll(status)
      | options: options,
        auto_accept: auto_accept,
        time_zone: @longest_zone,
        duration_minutes: 43_199
    }

    %{schedule: nil, date_poll: poll}
  end

  # 18:00 in Paris is 16:00 UTC in June.
  defp date_poll(status) do
    %DatePoll{
      date_poll_id: @date_poll_id,
      status: status,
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
  end

  defp event(changes \\ %{}) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "draft",
        mode: :fixed_date,
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        }
      },
      changes
    )
  end
end
