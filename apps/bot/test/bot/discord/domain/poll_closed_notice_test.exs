defmodule Bot.Discord.Domain.PollClosedNoticeTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.PollClosedNotice
  alias Bot.Discord.Domain.PostMessage

  @envelope_id "0193f1a2-7b3c-7def-8123-000000000003"
  @first_option_id "0193f1a2-7b3c-7def-8123-456789abcd11"
  @second_option_id "0193f1a2-7b3c-7def-8123-456789abcd12"
  @third_option_id "0193f1a2-7b3c-7def-8123-456789abcd13"

  # Sent on its own, outside the event post: it names the event, gives
  # each date option with its tally, what leads, and where to pick the
  # date, from the setup card that Details opens on the event post. Its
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
            "Pick the date from the event's setup card: on " <>
            "[the event post](https://discord.com/channels/1100000000000000001/1578694137836750001), " <>
            "click Details, then Setup card.",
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

    assert PollClosedNotice.notice(event, @envelope_id) == expected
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
        PollClosedNotice.notice(event(options, unquote(Macro.escape(leader))), @envelope_id)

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
          unquote(envelope_id)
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
