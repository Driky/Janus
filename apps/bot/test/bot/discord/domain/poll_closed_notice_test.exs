defmodule Bot.Discord.Domain.PollClosedNoticeTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.PollClosedNotice
  alias Bot.Discord.Domain.PostMessage

  @envelope_id "0193f1a2-7b3c-7def-8123-000000000003"
  @first_option_id "0193f1a2-7b3c-7def-8123-456789abcd11"
  @second_option_id "0193f1a2-7b3c-7def-8123-456789abcd12"
  @third_option_id "0193f1a2-7b3c-7def-8123-456789abcd13"
  # Every date option is still ahead.
  @now ~U[2099-06-10 16:00:30Z]

  # Sent on its own, outside the event post: it names the event, gives
  # each date option with its tally, what leads, and where to pick the
  # date, from the setup card that Details opens on the event post, or
  # /event view once a moderator deleted that post, in the event's Discord
  # server since the bot's commands are not offered in direct messages. Its
  # footer marks it as the notice of this domain event, so a run that
  # resumes a stopped one finds it.
  test "tells the organizer that the poll closed and the date is theirs to pick, with the tally and the clear leader" do
    event =
      event(
        [option(@first_option_id, 13, 2, 1), option(@second_option_id, 14, 1, 0)],
        {:clear_leader, @first_option_id}
      )

    expected = %{
      content:
        "The date poll of **Picnic by the lake** closed at its deadline. The date is yours " <>
          "to pick.",
      embed: %{
        title: "Picnic by the lake",
        description:
          "Sat 13 Jun 2099, 18:00 (Europe/Paris) leads.\n\n" <>
            "Pick the date from the event's setup card: click Details on " <>
            "[the event's post](https://discord.com/channels/1100000000000000001/1578694137836750001), " <>
            "or use /event view in its Discord server, then Setup card.",
        fields: [
          %{
            name: "Date options (Europe/Paris, then your time zone)",
            value:
              "Sat 13 Jun 2099, 18:00 · <t:4085049600:f> · 2 yes · 1 if needed · leads\n" <>
                "Sun 14 Jun 2099, 18:00 · <t:4085136000:f> · 1 yes"
          },
          %{name: "Date poll", value: "Closed at its deadline: the date is yours to pick."},
          %{name: "Duration", value: "3 hours"}
        ],
        footer: "Poll-closed notice #{@envelope_id}"
      }
    }

    assert PollClosedNotice.notice(event, @envelope_id, @now) == expected
  end

  # The server was down from before the deadline until past a start: the
  # leading date can no longer be picked, so the notice must not call for
  # it. A start at the current instant has not passed, as for the server.
  test "says a leading date whose start has passed can no longer be picked, and what can be done instead" do
    event =
      event(
        [option(@first_option_id, 13, 2, 1), option(@second_option_id, 14, 1, 0)],
        {:clear_leader, @first_option_id}
      )

    after_the_first = ~U[2099-06-13 16:00:01Z]

    notice = PollClosedNotice.notice(event, @envelope_id, after_the_first)

    assert {notice.content, notice.embed.description} ==
             {"The date poll of **Picnic by the lake** closed at its deadline. The date is " <>
                "yours to pick.",
              "Sat 13 Jun 2099, 18:00 (Europe/Paris) leads, but its start has passed, so it " <>
                "can no longer be picked.\n\n" <>
                "Pick another date option, open another date poll or set the date from the " <>
                "event's setup card: click Details on " <>
                "[the event's post](https://discord.com/channels/1100000000000000001/1578694137836750001), " <>
                "or use /event view in its Discord server, then Setup card."}
  end

  test "calls for the leading date to be picked while its start has not passed" do
    event = event([option(@first_option_id, 13, 2, 1)], {:clear_leader, @first_option_id})
    at_its_start = ~U[2099-06-13 16:00:00Z]

    assert PollClosedNotice.notice(event, @envelope_id, at_its_start) ==
             PollClosedNotice.notice(event, @envelope_id, @now)
  end

  # The same for a tie: Pick date leaves out the options that have passed,
  # so the notice says which can no longer be picked, and that any other
  # one still ahead can, tied or not.
  for {label, tied_ids, after_the_passed, expected_outcome} <- [
        {"one of the tied dates has passed", [@first_option_id, @second_option_id],
         ~U[2099-06-13 16:00:01Z],
         "It is a tie between Sat 13 Jun 2099, 18:00 and Sun 14 Jun 2099, 18:00 (Europe/Paris). " <>
           "The start of Sat 13 Jun 2099, 18:00 has passed, so it can no longer be picked. Any " <>
           "date option still ahead can be."},
        {"every tied date has passed, with another one ahead",
         [@first_option_id, @second_option_id], ~U[2099-06-14 16:00:01Z],
         "It is a tie between Sat 13 Jun 2099, 18:00 and Sun 14 Jun 2099, 18:00 (Europe/Paris). " <>
           "The start of Sat 13 Jun 2099, 18:00 and Sun 14 Jun 2099, 18:00 has passed, so they " <>
           "can no longer be picked. Any date option still ahead can be."}
      ] do
    test "says which of the tied dates can no longer be picked once #{label}" do
      options = [
        option(@first_option_id, 13, 1, 0),
        option(@second_option_id, 14, 1, 0),
        option(@third_option_id, 15, 0, 0)
      ]

      event = event(options, {:tie, unquote(tied_ids)})

      notice =
        PollClosedNotice.notice(event, @envelope_id, unquote(Macro.escape(after_the_passed)))

      [outcome, what_to_do] = String.split(notice.embed.description, "\n\n")

      assert {outcome, what_to_do =~ ~r/^Pick another date option, open another date poll or set/} ==
               {unquote(expected_outcome), true}
    end
  end

  test "says there is no date left to pick once the start of every date option has passed, whatever leads" do
    event =
      event(
        [option(@first_option_id, 13, 1, 0), option(@second_option_id, 14, 1, 0)],
        {:tie, [@first_option_id, @second_option_id]}
      )

    after_every_option = ~U[2099-06-14 16:00:01Z]

    notice = PollClosedNotice.notice(event, @envelope_id, after_every_option)

    assert {notice.content, notice.embed.description, Enum.at(notice.embed.fields, 1)} ==
             {"The date poll of **Picnic by the lake** closed at its deadline, and the start of " <>
                "every date option has passed. Its date is yours to set.",
              "It is a tie between Sat 13 Jun 2099, 18:00 and Sun 14 Jun 2099, 18:00 " <>
                "(Europe/Paris).\n\n" <>
                "Open another date poll or set the date from the event's setup card: click Details on " <>
                "[the event's post](https://discord.com/channels/1100000000000000001/1578694137836750001), " <>
                "or use /event view in its Discord server, then Setup card.",
              %{
                name: "Date poll",
                value: "Closed at its deadline: none of its date options can be picked any more."
              }}
  end

  # A tie names the options it is between, since only the organizers can
  # settle it.
  for {label, options, leader, outcome} <- [
        {"a tie between two options",
         [{@first_option_id, 13, 1, 0}, {@second_option_id, 14, 1, 0}],
         {:tie, [@first_option_id, @second_option_id]},
         "It is a tie between Sat 13 Jun 2099, 18:00 and Sun 14 Jun 2099, 18:00 (Europe/Paris)."},
        {"a tie between three options",
         [
           {@first_option_id, 13, 1, 0},
           {@second_option_id, 14, 1, 0},
           {@third_option_id, 15, 1, 0}
         ], {:tie, [@first_option_id, @second_option_id, @third_option_id]},
         "It is a tie between Sat 13 Jun 2099, 18:00, Sun 14 Jun 2099, 18:00 and " <>
           "Mon 15 Jun 2099, 18:00 (Europe/Paris)."},
        {"nobody available", [{@first_option_id, 13, 0, 0}, {@second_option_id, 14, 0, 0}], :none,
         "Nobody is available on any of the date options."}
      ] do
    test "says the vote came to #{label}" do
      options =
        for {option_id, day, yes_count, if_needed_count} <- unquote(Macro.escape(options)),
            do: option(option_id, day, yes_count, if_needed_count)

      notice =
        PollClosedNotice.notice(event(options, unquote(Macro.escape(leader))), @envelope_id, @now)

      [outcome, _where_to_pick] = String.split(notice.embed.description, "\n\n")
      assert outcome == unquote(outcome)
    end
  end

  # An organizer's direct message channel holds the notices of every event
  # they run, and what they write there themselves: only the bot's own
  # message with the marker of this domain event is this notice.
  for {label, own?, envelope_id, sent?} <- [
        {"the bot's notice of the domain event", true, @envelope_id, true},
        {"the bot's notice of another domain event", true, "0193f1a2-7b3c-7def-8123-000000000004",
         false},
        {"someone else's message with the same marker", false, @envelope_id, false}
      ] do
    test "tells whether the notice was sent from #{label}: #{sent?}" do
      options = [option(@first_option_id, 13, 1, 0)]

      notice =
        PollClosedNotice.notice(
          event(options, {:clear_leader, @first_option_id}),
          unquote(envelope_id),
          @now
        )

      message = %PostMessage{
        id: "1578694137836760001",
        own?: unquote(own?),
        content: notice.content,
        footer: notice.embed.footer
      }

      assert PollClosedNotice.sent?([message], @envelope_id) == unquote(sent?)
    end
  end

  # Discord refuses a text over 2000 characters, an embed's description
  # over 4096 and an embed over 6000: the most date options a poll holds,
  # all tied, named again once they have passed, with the longest counts,
  # and a title whose every grapheme is several characters, all escaped.
  for {label, now} <- [
        {"25 tied date options", @now},
        {"25 tied date options, all but the last one passed", ~U[2099-06-25 15:59:59Z]}
      ] do
    test "stays within Discord's limits with #{label} and the longest title" do
      most_text = 2000
      most_description = 4096
      most_embed = 6000

      options =
        for n <- 1..25 do
          option_id = "0193f1a2-7b3c-7def-8123-4567890000#{10 + n}"
          option(option_id, n, 9_999, 9_999)
        end

      event = event(options, {:tie, Enum.map(options, & &1.option_id)})
      title = String.duplicate("*́̂̃", 100)

      %{content: content, embed: embed} =
        PollClosedNotice.notice(%{event | title: title}, @envelope_id, unquote(Macro.escape(now)))

      texts =
        [embed.title, embed.description, embed.footer] ++
          Enum.flat_map(embed.fields, &[&1.name, &1.value])

      assert DiscordText.character_count(content) <= most_text
      assert DiscordText.character_count(embed.description) <= most_description
      assert DiscordText.character_count(Enum.join(texts)) <= most_embed
      assert Enum.all?(embed.fields, &EventCard.fits_in_field?(&1.value))
    end
  end

  defp option(option_id, day, yes_count, if_needed_count) do
    %{
      option_id: option_id,
      starts_at: DateTime.new!(Date.new!(2099, 6, day), ~T[16:00:00Z]),
      yes_count: yes_count,
      if_needed_count: if_needed_count
    }
  end

  defp event(options, leader) do
    %Event{
      event_id: "0193f1a2-7b3c-7def-8123-456789abcdef",
      title: "Picnic by the lake",
      description: "",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: %DatePoll{
        date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
        status: "closed",
        deadline_at: ~U[2026-12-06 10:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        options: options,
        leader: leader
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{
        forum_channel_id: "1578694137836732426",
        post_id: "1578694137836750001"
      }
    }
  end
end
