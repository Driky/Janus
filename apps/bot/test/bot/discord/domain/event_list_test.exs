defmodule Bot.Discord.Domain.EventListTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Domain.EventSchedule

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # The lists already shown carry these custom IDs, so they are never
  # renamed: the other tests name them through the functions.
  # A call for interest's date, which the server says is tentative.
  @tentative_schedule %EventSchedule{
    starts_at: ~U[2026-12-12 18:00:00Z],
    ends_at: ~U[2026-12-12 21:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    tentative: true
  }

  test "names its dropdown's and buttons' actions as the lists already shown carry them" do
    expected_actions = %{
      open: "open_listed_event",
      newer: "list_newer_events",
      older: "list_older_events",
      refresh: "refresh_event_list"
    }

    actions = %{
      open: EventList.open_action(),
      newer: EventList.newer_action(),
      older: EventList.older_action(),
      refresh: EventList.refresh_action()
    }

    assert actions == expected_actions
  end

  # Sat 12 Dec 2026, 19:00 in Paris, as each viewer's Discord writes it
  # in their own zone.
  test "lists each event of the page in a field named by its title, with when it starts for the viewer, its status and theirs" do
    expected_fields = [
      %{
        name: "Picnic by the lake",
        value:
          "<t:1797098400:F> (<t:1797098400:R>)\n" <>
            "Scheduled · Your status: Interested"
      }
    ]

    card = EventList.card(page([entry(%{participation_status: "interested"})]), :first)

    assert card.fields == expected_fields
  end

  # A call for interest with no date yet, or a date poll still open, has
  # no start.
  test "says an event with no start yet has no date" do
    expected_value = "No date yet\nGauging interest · Your status: Interested"

    no_date =
      entry(%{
        status: "gauging_interest",
        mode: :call_for_interest,
        schedule: nil,
        participation_status: "interested"
      })

    [field] = EventList.card(page([no_date]), :first).fields

    assert field.value == expected_value
  end

  # A call for interest's date may still move, marked as every card marks
  # it.
  test "marks a call for interest's start as tentative" do
    expected_value =
      "<t:1797098400:F> (<t:1797098400:R>) (tentative)\n" <>
        "Gauging interest · Your status: Interested"

    tentative =
      entry(%{
        status: "gauging_interest",
        mode: :call_for_interest,
        schedule: @tentative_schedule,
        participation_status: "interested"
      })

    [field] = EventList.card(page([tentative]), :first).fields

    assert field.value == expected_value
  end

  # A call for interest whose date was set is scheduled with its date
  # fixed for good: the server says it is no longer tentative.
  test "draws the start of a call for interest whose date was set unmarked" do
    expected_value =
      "<t:1797098400:F> (<t:1797098400:R>)\n" <>
        "Scheduled · Your status: Interested"

    date_set =
      entry(%{
        status: "scheduled",
        mode: :call_for_interest,
        participation_status: "interested"
      })

    [field] = EventList.card(page([date_set]), :first).fields

    assert field.value == expected_value
  end

  # A Declined viewer is told in the words of the Can't make it button, a
  # Withdrawn one that they withdrew.
  for {status, in_words} <- [
        {"going", "Going"},
        {"declined", "Can't make it"},
        {"withdrawn", "Withdrawn"}
      ] do
    test "says the viewer's status in an event they are #{status} in" do
      expected_value =
        "<t:1797098400:F> (<t:1797098400:R>)\nScheduled · Your status: #{unquote(in_words)}"

      [field] =
        EventList.card(page([entry(%{participation_status: unquote(status)})]), :first).fields

      assert field.value == expected_value
    end
  end

  test "says the viewer is not on the roster of an event they have no participation in" do
    expected_value =
      "<t:1797098400:F> (<t:1797098400:R>)\nScheduled · Your status: Not on the roster"

    [field] = EventList.card(page([entry(%{participation_status: nil})]), :first).fields

    assert field.value == expected_value
  end

  # Discord reads a field's name as markdown: a title shows as typed.
  test "escapes the markdown of the title naming an event's field" do
    title = "**Big** _night_"
    expected_name = "\\*\\*Big\\*\\* \\_night\\_"

    [field] = EventList.card(page([entry(%{title: title})]), :first).fields

    assert field.name == expected_name
  end

  # A title holds up to 100 graphemes, which escaping can make longer, so
  # the field's name is cut to 100 characters to keep the card within
  # Discord's 6000, never between a backslash and what it escapes.
  test "cuts the escaped title naming an event's field to 100 characters, on whole graphemes" do
    title = String.duplicate("a!", 50)
    expected_name = String.duplicate("a\\!", 33) <> "…"

    [field] = EventList.card(page([entry(%{title: title})]), :first).fields

    assert field.name == expected_name
  end

  # The option's value is the event's ID: the dropdown itself is tied to
  # no event. Its description renders no timestamp markup, so the date is
  # written in the event's zone, a plain date.
  test "offers a dropdown to open an event of the page, each option its title, its date and status, and its ID" do
    {:ok, open_id} = ButtonId.new(EventList.open_action())

    expected_picker = %{
      button_id: open_id,
      placeholder: "Open an event",
      options: [
        %{
          label: "Picnic by the lake",
          description: "Sat 12 Dec 2026 · Scheduled",
          value: @event_id
        }
      ]
    }

    card = EventList.card(page([entry(%{})]), :first)

    assert card.picker == expected_picker
  end

  for {label, fields, expected_description} <- [
        {"a call for interest's date as tentative",
         %{status: "gauging_interest", mode: :call_for_interest, schedule: @tentative_schedule},
         "Sat 12 Dec 2026 (tentative) · Gauging interest"},
        {"an event with no start yet as having no date",
         %{status: "gauging_interest", mode: :call_for_interest, schedule: nil},
         "No date yet · Gauging interest"}
      ] do
    test "describes in its option #{label}" do
      expected_description = unquote(expected_description)

      %{picker: %{options: [option]}} =
        EventList.card(page([entry(unquote(Macro.escape(fields)))]), :first)

      assert option.description == expected_description
    end
  end

  # Discord takes an option's label of at most 100 characters, counted in
  # code points, while a title holds 100 graphemes, an accent written
  # with a combining mark taking two.
  test "cuts the title labelling an event's option to 100 characters, on whole graphemes" do
    accented = "e\u0301"
    title = String.duplicate(accented, 100)
    expected_label = String.duplicate(accented, 49) <> "…"

    %{picker: %{options: [option]}} = EventList.card(page([entry(%{title: title})]), :first)

    assert option.label == expected_label
  end

  # Newer carries the newest event of the page, Older its oldest, and
  # Refresh, tied to no event, redraws the first page.
  test "offers Newer and Older when events lie beyond the page on each side, then Refresh" do
    newest_id = "0193f1a2-7b3c-7def-8123-456789abcdf0"
    oldest_id = @event_id
    {:ok, newer_id} = ButtonId.new(EventList.newer_action(), newest_id)
    {:ok, older_id} = ButtonId.new(EventList.older_action(), oldest_id)
    {:ok, refresh_id} = ButtonId.new(EventList.refresh_action())

    expected_controls = [
      %{label: "Newer", button_id: newer_id},
      %{label: "Older", button_id: older_id},
      %{label: "Refresh", button_id: refresh_id}
    ]

    entries = [entry(%{event_id: newest_id}), entry(%{event_id: oldest_id})]
    card = EventList.card(page(entries, %{has_older: true, has_newer: true}), :paged)

    assert card.controls == expected_controls
  end

  for {label, beyond, expected_labels} <- [
        {"nothing", %{}, ["Refresh"]},
        {"older events only", %{has_older: true}, ["Older", "Refresh"]},
        {"newer events only", %{has_newer: true}, ["Newer", "Refresh"]}
      ] do
    test "offers no way to a side of the page with no event beyond it, when #{label} lies beyond" do
      expected_labels = unquote(expected_labels)

      card = EventList.card(page([entry(%{})], unquote(Macro.escape(beyond))), :paged)

      assert Enum.map(card.controls, & &1.label) == expected_labels
    end
  end

  # Discord refuses a dropdown with no option, and there is nothing to
  # page to or refresh into but what a new /events shows.
  test "says a Discord server with no event the viewer may see has none yet, with nothing to click" do
    expected_card = %{
      title: "Events",
      description: "No events in this Discord server yet.",
      fields: [],
      picker: nil,
      controls: []
    }

    card = EventList.card(page([]), :first)

    assert card == expected_card
  end

  # The events beyond the page clicked on may no longer be there for the
  # viewer by the time they click: Refresh shows the first page again.
  test "says a page paged to that holds no event that there are no more events this way, with Refresh" do
    {:ok, refresh_id} = ButtonId.new(EventList.refresh_action())

    expected_card = %{
      title: "Events",
      description: "No more events this way.",
      fields: [],
      picker: nil,
      controls: [%{label: "Refresh", button_id: refresh_id}]
    }

    card = EventList.card(page([], %{has_newer: true}), :paged)

    assert card == expected_card
  end

  # Graphemes of one to four code points, markdown the title escapes
  # among them; the server trims a title, so it starts with one that is
  # no whitespace, and holds 1 to 100 graphemes.
  @graphemes ["a", " ", "*", "_", "é", "e\u0301", "👍🏽", "🇫🇷"]
  @statuses ["draft", "gauging_interest", "scheduled", "took_place", "settling_up", "cancelled"]

  # No date, a date in a zone the bot knows, one in a zone it does not,
  # whose date says UTC, and the last second of year 9999, whose
  # timestamp is the longest.
  @schedules [
    nil,
    %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180
    },
    %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 21:00:00Z],
      time_zone: "Mars/Olympus_Mons",
      duration_minutes: 180
    },
    %EventSchedule{
      starts_at: ~U[9999-12-31 22:59:59Z],
      ends_at: ~U[9999-12-31 23:59:59Z],
      time_zone: "Europe/Paris",
      duration_minutes: 60
    }
  ]

  # Discord refuses an embed over 6000 characters in all (title,
  # description, field names and values), a description over 4096, more
  # than 25 fields, a field name over 256 or a value over 1024, a
  # dropdown of more than 25 options, and an option's label or
  # description over 100 or empty.
  property "draws every page of up to 25 events within Discord's limits on an embed and a dropdown" do
    check all entries <-
                list_of(
                  fixed_map(%{
                    first: member_of(@graphemes -- [" "]),
                    rest: list_of(member_of(@graphemes), max_length: 99),
                    status: member_of(@statuses),
                    mode: member_of([:fixed_date, :call_for_interest]),
                    schedule: member_of(@schedules),
                    participation_status:
                      member_of([nil, "interested", "going", "declined", "withdrawn"])
                  }),
                  max_length: 25
                ),
              has_older <- boolean(),
              has_newer <- boolean(),
              which <- member_of([:first, :paged]) do
      page =
        page(
          Enum.map(entries, fn generated ->
            generated
            |> Map.drop([:first, :rest])
            |> Map.put(:title, Enum.join([generated.first | generated.rest]))
            |> entry()
          end),
          %{has_older: has_older, has_newer: has_newer}
        )

      card = EventList.card(page, which)
      %{options: options} = card.picker || %{options: []}

      texts =
        [card.title, card.description || ""] ++ Enum.flat_map(card.fields, &[&1.name, &1.value])

      option_texts = Enum.flat_map(options, &[&1.label, &1.description])

      assert {
               Enum.sum(Enum.map(texts, &DiscordText.character_count/1)) <= 6000,
               DiscordText.character_count(card.description || "") <= 4096,
               length(card.fields) <= 25,
               Enum.all?(card.fields, &(DiscordText.character_count(&1.name) in 1..256)),
               Enum.all?(card.fields, &(DiscordText.character_count(&1.value) in 1..1024)),
               length(options) <= 25,
               Enum.all?(option_texts, &(DiscordText.character_count(&1) in 1..100))
             } == {true, true, true, true, true, true, true}
    end
  end

  defp page(entries, beyond \\ %{}),
    do:
      struct!(
        EventListPage,
        Map.merge(%{entries: entries, has_older: false, has_newer: false}, beyond)
      )

  defp entry(fields) do
    struct!(
      EventListEntry,
      Map.merge(
        %{
          event_id: @event_id,
          title: "Picnic by the lake",
          status: "scheduled",
          mode: :fixed_date,
          schedule: %EventSchedule{
            starts_at: ~U[2026-12-12 18:00:00Z],
            ends_at: ~U[2026-12-12 21:00:00Z],
            time_zone: "Europe/Paris",
            duration_minutes: 180
          },
          participation_status: nil
        },
        fields
      )
    )
  end
end
