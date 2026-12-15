defmodule Bot.Discord.Domain.PollBumpTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.MentionReply
  alias Bot.Discord.Domain.PollBump
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.StatusCard

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 7
  # 18:00 in Paris is 16:00 UTC in June.
  @poll %DatePoll{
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
        yes_count: 1,
        if_needed_count: 0
      }
    ]
  }

  # It names people, not what they have left undone: the post is public.
  # The Vote button is the status card's.
  test "mentions those it names in one message, with the poll's deadline and the Vote button" do
    user_ids = ["80351110224678913", "80351110224678914"]
    {:ok, vote} = ButtonId.new(StatusCard.open_dates_tab_action(), @event_id)

    expected = [
      %{
        content: "The date poll is still open.\n<@80351110224678913> <@80351110224678914>",
        mentions: user_ids,
        embed: %{
          title: "Date poll",
          fields: [
            %{
              name: "Vote by",
              value:
                "Wed 10 Jun 2099, 18:00, Europe/Paris\n" <>
                  "In your time zone: <t:4084790400:F> (<t:4084790400:R>)"
            }
          ],
          footer: "Bump, Event version 7"
        },
        buttons: [%{label: "Vote", button_id: vote}]
      }
    ]

    assert PollBump.messages(@event_id, @poll, @event_version, user_ids) == expected
  end

  test "splits mentions that do not fit one message over several, each a whole bump" do
    max_characters = 2000
    user_ids = for n <- 1..200, do: Integer.to_string(80_351_110_224_600_000 + n)

    messages = PollBump.messages(@event_id, @poll, @event_version, user_ids)

    assert {length(messages) > 1,
            Enum.all?(messages, &(String.length(&1.content) <= max_characters)),
            Enum.flat_map(messages, & &1.mentions),
            messages |> Enum.map(&{&1.embed, &1.buttons}) |> Enum.uniq() |> length()} ==
             {true, true, user_ids, 1}
  end

  # A post holds the bumps of every day of its poll: a run that resumes a
  # stopped one must not take another day's for its own.
  test "reads back by its marker whom it mentioned, not whom another day's bump did" do
    mentioned_today = "111111111111111111"
    mentioned_another_day = "222222222222222222"
    another_days_version = @event_version - 1
    [of_the_day] = PollBump.messages(@event_id, @poll, @event_version, [mentioned_today])
    [another] = PollBump.messages(@event_id, @poll, another_days_version, [mentioned_another_day])

    posted =
      for message <- [of_the_day, another] do
        %PostMessage{
          id: "1",
          own?: true,
          content: message.content,
          footer: message.embed.footer
        }
      end

    assert MentionReply.mentioned(posted, PollBump.marker(@event_version)) ==
             MapSet.new([mentioned_today])
  end
end
