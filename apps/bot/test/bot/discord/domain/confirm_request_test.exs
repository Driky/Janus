defmodule Bot.Discord.Domain.ConfirmRequestTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.PostMessage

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
    {:ok, going} = ButtonId.new("confirm_attendance", @event_id, @event_version)
    {:ok, cant_make_it} = ButtonId.new("decline_participation", @event_id, @event_version)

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

    assert ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, user_ids) ==
             expected
  end

  # The request asks only while its domain event set the event's date, so
  # that domain event's Event version is the number of the date: a click
  # on Going or Can't make it of a request posted before the date moved
  # again records nothing for a date the member never saw.
  test "draws its Going and Can't make it for the date its domain event set, numbered by that domain event's Event version" do
    user_ids = ["80351110224678913"]
    {:ok, going} = ButtonId.new("confirm_attendance", @event_id, @event_version)
    {:ok, cant_make_it} = ButtonId.new("decline_participation", @event_id, @event_version)

    expected_buttons = [
      %{label: "Going", button_id: going},
      %{label: "Can't make it", button_id: cant_make_it}
    ]

    [message] =
      ConfirmRequest.messages(:rescheduled, @event_id, @schedule, @event_version, user_ids)

    assert message.buttons == expected_buttons
  end

  # After a reschedule, everyone Interested, those whose Going it
  # cleared included, is asked again: the request says the date changed
  # and gives the new one, with the same buttons and the marker of the
  # reschedule's Event version. Most of those asked never said they were
  # coming, so it asks whether they can make it, not whether they still
  # come.
  test "asks those it names to confirm again once the date changed, giving the new date" do
    user_ids = ["80351110224678913"]

    [first_request] =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, user_ids)

    expected = [
      %{
        first_request
        | content:
            "The date changed. Can you make it on the new date? Click Going, or Can't make it.\n" <>
              "<@80351110224678913>",
          embed: %{first_request.embed | title: "The date changed"}
      }
    ]

    assert ConfirmRequest.messages(:rescheduled, @event_id, @schedule, @event_version, user_ids) ==
             expected
  end

  # Discord takes at most 2000 characters in a message's text: mentions
  # that do not fit one message go on in the next, each a whole request
  # with the date and the buttons, so whoever opens any of them can
  # answer. Every Discord user asked is mentioned once, in the order
  # given, by the message whose mentions resolve for them, whichever
  # wording the request has. A snowflake has 17 to 20 digits.
  property "splits the mentions over messages of at most 2000 characters, each a whole request" do
    user_id =
      map(integer(10_000_000_000_000_000..18_446_744_073_709_551_615), &Integer.to_string/1)

    check all why <- member_of([:date_set, :rescheduled]),
              user_ids <- uniq_list_of(user_id, min_length: 1, max_length: 400) do
      messages = ConfirmRequest.messages(why, @event_id, @schedule, @event_version, user_ids)

      assert Enum.all?(messages, &(String.length(&1.content) <= 2000))
      assert Enum.flat_map(messages, & &1.mentions) == user_ids

      assert Enum.all?(messages, fn message ->
               Regex.scan(~r/<@(\d+)>/, message.content, capture: :all_but_first)
               |> List.flatten() == message.mentions
             end)

      assert messages |> Enum.map(&{&1.embed, &1.buttons}) |> Enum.uniq() |> length() == 1
    end
  end

  # A replay of the domain event finds whom the request asked already:
  # the bot's own messages carrying this Event version's marker, never a
  # member's message copying it, nor the request of another domain event.
  test "reads whom the bot's request of this Event version asked, from the messages of a post" do
    [request] =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, [
        "111111111111111111"
      ])

    [other_version] =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, 8, ["222222222222222222"])

    [copied] =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, [
        "333333333333333333"
      ])

    posted = [
      posted(request, true),
      posted(other_version, true),
      posted(copied, false),
      %PostMessage{id: "4", own?: true, content: "<@444444444444444444>", footer: nil}
    ]

    assert ConfirmRequest.asked(posted, @event_version) == MapSet.new(["111111111111111111"])
  end

  # Whatever the bot posts, it reads back whom it asked: the format is
  # written and read in one place.
  property "reads back exactly whom its messages ask" do
    user_id =
      map(integer(10_000_000_000_000_000..18_446_744_073_709_551_615), &Integer.to_string/1)

    check all user_ids <- uniq_list_of(user_id, min_length: 1, max_length: 200) do
      posted =
        :date_set
        |> ConfirmRequest.messages(@event_id, @schedule, @event_version, user_ids)
        |> Enum.map(&posted(&1, true))

      assert ConfirmRequest.asked(posted, @event_version) == MapSet.new(user_ids)
    end
  end

  # The request is posted after a run first claimed it, so the lookup
  # reads the post from then on, as a message ID: a snowflake counts its
  # creation time from Discord's epoch, and a minute is allowed for
  # Discord's clock and the database's to differ.
  test "looks for a request in the messages posted from a minute before it was first claimed" do
    first_claimed_at = ~U[2026-12-01 18:30:00Z]
    a_minute_before = "1577391080079360000"

    assert ConfirmRequest.lookup_after(first_claimed_at) == a_minute_before
  end

  # A message as Discord gives it back once posted, by the bot or not.
  defp posted(message, own?),
    do: %PostMessage{id: "1", own?: own?, content: message.content, footer: message.embed.footer}
end
