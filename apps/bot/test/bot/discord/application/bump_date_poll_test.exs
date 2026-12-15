defmodule Bot.Discord.Application.BumpDatePollTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.BumpDatePoll
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PollBump
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.RosterParticipant

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 7
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  @scheduled_tag_id "1578694137836731003"
  # The run's name in its claim, and how long the claim holds the bump.
  @claimant "5b0f2d43-7c55-4a8e-9f5e-0c1d2e3f4a5b"
  @claim_lease 25_000
  # The bump of this domain event, as the server records it.
  @effect %{effect: "poll_bump", event_id: @event_id, event_version: @event_version}
  # When a run first claimed the bump, and a minute before, as a message
  # ID: a resumed run reads the post from there on.
  @first_claimed_at ~U[2026-12-01 23:30:04Z]
  @lookup_after "1577466594328576000"

  # Ada has voted. Bea, Interested, and Dan, Going, have not. Nor has
  # Cleo, who has no Discord account.
  @ada %RosterParticipant{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
    display_name: "Ada",
    discord_user_id: "80351110224678911",
    status: "interested"
  }
  @bea %RosterParticipant{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11",
    display_name: "Bea",
    discord_user_id: "80351110224678912",
    status: "interested"
  }
  @cleo %RosterParticipant{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12",
    display_name: "Cleo",
    discord_user_id: nil,
    status: "interested"
  }
  @dan %RosterParticipant{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e13",
    display_name: "Dan",
    discord_user_id: "80351110224678914",
    status: "going"
  }

  @date_poll %DatePoll{
    date_poll_id: @date_poll_id,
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
    ],
    voter_ids: [@ada.person_id]
  }

  # A web-only Person is not mentioned: only email, once it exists, reaches
  # them.
  test "mentions the participants on the roster with a Discord account who have not voted, in one reply" do
    stub_draw(event(%{}))
    stub_roster([@ada, @bea, @cleo, @dan])
    trace_posted()

    expected =
      PollBump.messages(@event_id, @date_poll, @event_version, [
        @bea.discord_user_id,
        @dan.discord_user_id
      ])

    assert BumpDatePoll.run(ports(), request()) == {:ok, {:mentioned, 2}}
    assert received_in_order(2) == Enum.map(expected, &{:posted, &1}) ++ [:nothing]
  end

  test "completes the bump once it is posted" do
    stub_draw(event(%{}))
    stub_roster([@bea])
    test_pid = self()

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message ->
      send(test_pid, :posted)
      :ok
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn @effect ->
      send(test_pid, :completed)
      :ok
    end)

    {:ok, _outcome} = BumpDatePoll.run(ports(), request())

    assert received_in_order(2) == [:posted, :completed]
  end

  # It waited in the stream, the bot down or the Event frozen, or a run
  # failed for that long. No mock is set to answer: the post is not drawn,
  # and nothing is claimed.
  test "posts nothing for a bump recorded more than an hour ago" do
    over_an_hour_later = ~U[2026-12-01 00:30:00.000001Z]

    assert BumpDatePoll.run(ports(), request(over_an_hour_later)) == {:ok, :too_late}
  end

  test "posts a bump recorded an hour ago" do
    an_hour_later = ~U[2026-12-01 00:30:00.000000Z]
    stub_draw(event(%{}))
    stub_roster([@bea])
    trace_posted()

    assert BumpDatePoll.run(ports(), request(an_hour_later)) == {:ok, {:mentioned, 1}}
  end

  # Nothing is claimed nor posted.
  for {label, roster, outcome} <- [
        {"everyone on the roster has voted", [@ada], :everyone_voted},
        {"the roster is empty", [], :everyone_voted},
        {"nobody who has not voted has a Discord account", [@ada, @cleo], :nobody_to_mention}
      ] do
    test "posts nothing when #{label}" do
      stub_draw(event(%{}))
      stub_roster(unquote(Macro.escape(roster)))
      deny(Bot.ServerMock, :claim_one_time_effect, 3)
      deny(Bot.ForumPostsMock, :post_message, 2)

      assert BumpDatePoll.run(ports(), request()) == {:ok, unquote(outcome)}
    end
  end

  # The domain event may be handled long after the bump was due (a replay,
  # the retry of a frozen Event): the vote it calls to is over.
  for {label, changes, outcome} <- [
        {"the poll is closed", %{date_poll: %{@date_poll | status: "closed"}}, :poll_closed},
        {"another date poll replaced it",
         %{date_poll: %{@date_poll | date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd02"}},
         :poll_replaced},
        {"the event is scheduled", %{status: "scheduled", date_poll: nil},
         {:not_picking_a_date, "scheduled"}},
        {"the event is cancelled", %{status: "cancelled", date_poll: nil},
         {:not_picking_a_date, "cancelled"}}
      ] do
    test "posts nothing once #{label}" do
      stub_draw(event(unquote(Macro.escape(changes))))
      deny(Bot.ServerMock, :claim_one_time_effect, 3)
      deny(Bot.ForumPostsMock, :post_message, 2)

      assert BumpDatePoll.run(ports(), request()) == {:ok, unquote(Macro.escape(outcome))}
    end
  end

  test "posts nothing, failing nothing, when the server no longer shows the event" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    assert BumpDatePoll.run(ports(), request()) == {:ok, :event_gone}
  end

  test "posts nothing, failing nothing, when a moderator deleted the post" do
    stub_draw(event(%{}))

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_message}
    end)

    assert BumpDatePoll.run(ports(), request()) == {:ok, {:post_gone, @post_id}}
  end

  # A replay finds the bump completed; the second bot of an overlapping
  # deploy finds it held by the first, and fails, so the server's retry
  # finds it completed or resumes it.
  for {claim, outcome} <- [
        {:completed, {:ok, :bumped_already}},
        {:held, {:error, {:claim_bump, :held}}}
      ] do
    test "posts nothing when the claim answers #{claim}" do
      stub_draw(event(%{}))
      stub_roster([@bea])
      stub_claim(unquote(claim))
      deny(Bot.ForumPostsMock, :post_message, 2)

      assert BumpDatePoll.run(ports(), request()) == unquote(Macro.escape(outcome))
    end
  end

  # A run stopped between two messages of its bump left the first posted.
  test "mentions only those a stopped run did not, when it resumes its bump" do
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster([@bea, @dan])
    trace_posted()

    [posted] =
      PollBump.messages(@event_id, @date_poll, @event_version, [@bea.discord_user_id])

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, @lookup_after ->
      {:ok,
       [
         %PostMessage{
           id: "1578694137836760001",
           own?: true,
           content: posted.content,
           footer: posted.embed.footer
         }
       ]}
    end)

    assert BumpDatePoll.run(ports(), request()) == {:ok, {:mentioned, 1}}
    assert [{:posted, %{mentions: mentions}}] = received_in_order(1)
    assert mentions == [@dan.discord_user_id]
  end

  test "posts mentions that do not fit one message over several" do
    people = 200

    roster =
      for n <- 1..people do
        %{
          @bea
          | person_id: "01937f2c-6a1b-7c3d-8e4f-#{100_000_000_000 + n}",
            discord_user_id: Integer.to_string(80_351_110_224_600_000 + n)
        }
      end

    user_ids = Enum.map(roster, & &1.discord_user_id)
    expected = PollBump.messages(@event_id, @date_poll, @event_version, user_ids)
    stub_draw(event(%{}))
    stub_roster(roster)
    trace_posted()

    assert BumpDatePoll.run(ports(), request()) == {:ok, {:mentioned, people}}
    assert received_in_order(length(expected)) == Enum.map(expected, &{:posted, &1})
  end

  # A step the server or Discord fails at fails the run with the step and
  # why, so the Event freezes and the server's retry posts the bump.
  for step <- [
        :read_event,
        :read_roster,
        :claim_bump,
        :read_messages,
        :post_bump,
        :complete_bump
      ] do
    test "fails with #{step} when that step is refused" do
      stub_draw(event(%{}))
      stub_claim({:resumed, @first_claimed_at})
      stub_roster([@bea])
      stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)
      stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)
      refuse(unquote(step))

      assert BumpDatePoll.run(ports(), request()) == {:error, {unquote(step), :rejected}}
    end
  end

  test "tries once more after a failure that may pass" do
    stub_draw(event(%{}))
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)
    expect(Bot.ServerMock, :get_event_roster, fn @event_id -> {:error, :unavailable} end)
    expect(Bot.ServerMock, :get_event_roster, fn @event_id -> {:ok, [@bea]} end)

    assert BumpDatePoll.run(ports(), request()) == {:ok, {:mentioned, 1}}
  end

  # The request of a bump recorded at 23:30, handled at `now`.
  defp request(now \\ ~U[2026-11-30 23:30:05Z]) do
    %{
      event_id: @event_id,
      event_version: @event_version,
      date_poll_id: @date_poll_id,
      occurred_at: ~U[2026-11-30 23:30:00Z],
      now: now
    }
  end

  defp trace_posted do
    test_pid = self()

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message})
      :ok
    end)
  end

  defp stub_roster(roster),
    do: stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:ok, roster} end)

  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, @claim_lease ->
      {:ok, claim}
    end)
  end

  # The read of the event refused is the one after the drawing's own two.
  defp refuse(:read_event) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 2, do: {:error, :rejected}, else: {:ok, event(%{})}
    end)
  end

  defp refuse(:read_roster),
    do: stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:error, :rejected} end)

  defp refuse(:claim_bump),
    do: stub(Bot.ServerMock, :claim_one_time_effect, fn _, _, _ -> {:error, :rejected} end)

  defp refuse(:read_messages),
    do: stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _ -> {:error, :rejected} end)

  defp refuse(:post_bump),
    do: stub(Bot.ForumPostsMock, :post_message, fn @post_id, _ -> {:error, :rejected} end)

  defp refuse(:complete_bump),
    do: stub(Bot.ServerMock, :complete_one_time_effect, fn @effect -> {:error, :rejected} end)

  # Every read of the event gives `event`, and the drawing of its recorded
  # post, open and already titled, goes through.
  defp stub_draw(event) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event} end)
    stub_claim(:first)
    stub(Bot.ServerMock, :complete_one_time_effect, fn @effect -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [post()]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
  end

  defp ports do
    %{
      server: Bot.ServerMock,
      forums: Bot.ForumsMock,
      posts: Bot.ForumPostsMock,
      retry_delay: 0,
      deadline: System.monotonic_time(:millisecond) + 60_000,
      attempt_time: 0,
      claimant: @claimant,
      claim_lease: @claim_lease,
      drawn: fn _outcome -> :ok end,
      not_read_again: fn _failure -> :ok end
    }
  end

  defp event(changes) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "picking_a_date",
        mode: :call_for_interest,
        schedule: nil,
        date_poll: @date_poll,
        discord_server_id: @guild_id,
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
        organizers: []
      },
      changes
    )
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags:
        for {id, name} <- [
              {@picking_a_date_tag_id, "Picking a date"},
              {@scheduled_tag_id, "Scheduled"},
              {"1578694137836731006", "Cancelled"}
            ] do
          %ForumTag{id: id, name: name, moderated: true, emoji_id: nil, emoji_name: nil}
        end,
      flags: 16
    }
  end

  defp post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@picking_a_date_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end
end
