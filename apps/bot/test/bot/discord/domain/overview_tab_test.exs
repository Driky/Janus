defmodule Bot.Discord.Domain.OverviewTabTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @viewer_person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @viewer_discord_user_id "80351110224678912"

  # Paris is on UTC+1 in December. The roster lists the viewer too, in
  # the order its participants joined.
  test "shows the event's title, when, duration, place, who is Interested and the viewer's status" do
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
        %{name: "Interested (2)", value: "<@80351110224678913>, <@80351110224678912>"},
        %{name: "Your status", value: "Interested"}
      ],
      footer: "Overview"
    }

    card = OverviewTab.card(view(%{roster: roster}))

    assert card == expected_card
  end

  # A call for interest has no start yet, so nothing to show in either
  # zone, nor a duration.
  test "says an event with no schedule has no date yet" do
    expected_fields = [
      %{name: "When", value: "No date yet."},
      %{name: "Place", value: "The boathouse, north shore"},
      %{name: "Interested (1)", value: "<@#{@viewer_discord_user_id}>"},
      %{name: "Your status", value: "Interested"}
    ]

    card = OverviewTab.card(view(%{event: %{event() | schedule: nil}}))

    assert card.fields == expected_fields
  end

  # Nothing sets a place yet, and Discord refuses a field with an empty
  # value.
  test "says an event with no place has none set yet" do
    expected_place_field = %{name: "Place", value: "No place set yet."}

    card = OverviewTab.card(view(%{event: %{event() | place: nil}}))

    assert Enum.find(card.fields, &(&1.name == "Place")) == expected_place_field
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

  # The server deploys before the bot, so it can put on the roster a
  # status this bot does not know yet, which is shown rather than
  # dropped, after the groups the bot knows.
  test "groups the participants of a status the bot does not know yet after the known ones" do
    roster = [
      participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", "80351110224678913", "going"),
      participant(@viewer_person_id, @viewer_discord_user_id, "interested")
    ]

    expected_groups = [
      %{name: "Interested (1)", value: "<@#{@viewer_discord_user_id}>"},
      %{name: "Going (1)", value: "<@80351110224678913>"}
    ]

    card = OverviewTab.card(view(%{roster: roster}))

    assert Enum.slice(card.fields, 3, 2) == expected_groups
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

    assert Enum.at(card.fields, 3) == expected_interested_field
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

    assert Enum.at(card.fields, 3) == %{name: "Interested (#{total})", value: expected_value}
  end

  # Nothing bounds a place yet, and Discord takes 1024 characters in a
  # field's value.
  test "cuts a place longer than Discord takes in a field to 1024 characters" do
    place = String.duplicate("a", 2000)
    expected_length = 1024

    card = OverviewTab.card(view(%{event: %{event() | place: place}}))

    place_field = Enum.find(card.fields, &(&1.name == "Place"))
    assert String.length(place_field.value) == expected_length
  end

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
