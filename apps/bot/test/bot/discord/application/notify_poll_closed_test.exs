defmodule Bot.Discord.Application.NotifyPollClosedTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.NotifyPollClosed
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PollClosedNotice
  alias Bot.Discord.Domain.PostMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 4
  @envelope_id "0193f1a2-7b3c-7def-8123-000000000003"
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  @scheduled_tag_id "1578694137836731003"
  @option_id "0193f1a2-7b3c-7def-8123-456789abcd11"
  # The poll that closed, and one opened on the event after it.
  @date_poll %DatePoll{
    date_poll_id: @date_poll_id,
    status: "closed",
    deadline_at: ~U[2026-12-06 10:00:00Z],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    bump_every_day: false,
    options: [
      %{
        option_id: @option_id,
        starts_at: ~U[2099-06-13 16:00:00Z],
        yes_count: 1,
        if_needed_count: 0
      }
    ],
    leader: {:clear_leader, @option_id}
  }
  @another_date_poll %{
    @date_poll
    | date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd02",
      status: "open"
  }
  # The run's name in its claim, and how long the claim holds the notice.
  @claimant "5b0f2d43-7c55-4a8e-9f5e-0c1d2e3f4a5b"
  @claim_lease 25_000
  # The notice of this domain event, as the server records it.
  @effect %{effect: "poll_closed_notice", event_id: @event_id, event_version: @event_version}
  # When a run first claimed the notice, and a minute before, as a message
  # ID: a resumed run reads the direct message channels from there on.
  @first_claimed_at ~U[2026-12-01 23:30:04Z]
  @lookup_after "1577466594328576000"
  # Two organizers with a Discord account, and the direct message channel
  # of each.
  @ada %EventOrganizer{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
    display_name: "Ada",
    discord_user_id: "80351110224678913"
  }
  @bea %EventOrganizer{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11",
    display_name: "Bea",
    discord_user_id: "80351110224678914"
  }
  @ada_channel "1578694137836790001"
  @bea_channel "1578694137836790002"
  # An organizer with no Discord account.
  @cleo %EventOrganizer{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12",
    display_name: "Cleo",
    discord_user_id: nil
  }

  # The post is drawn first, as for every handler of an event. Nothing is
  # posted in it: the forum posts mock takes no message. Cleo has no
  # Discord account: only email, once it exists, reaches them.
  test "draws the post, then sends each organizer with a Discord account the notice, and completes it" do
    event = event(%{organizers: [@ada, @bea, @cleo]})
    notice = PollClosedNotice.notice(event, @envelope_id)
    test_pid = self()
    stub_draw(event)
    stub_channels()

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      send(test_pid, :drawn)
      :ok
    end)

    expect(Bot.DirectMessagesMock, :send_notice, 2, fn channel_id, notice ->
      send(test_pid, {:sent, channel_id, notice})
      :ok
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn @effect ->
      send(test_pid, :completed)
      :ok
    end)

    expected_told = [{@ada.person_id, :sent}, {@bea.person_id, :sent}]

    assert NotifyPollClosed.run(ports(), request()) ==
             {:ok, {:told, expected_told, [@cleo.person_id]}}

    assert received_in_order(4) == [
             :drawn,
             {:sent, @ada_channel, notice},
             {:sent, @bea_channel, notice},
             :completed
           ]
  end

  # The domain event may be handled long after the poll closed (a replay,
  # the retry of a frozen Event): the date is set, the event is off, or a
  # new poll is open, and nobody has a date to pick any more. Nothing is
  # claimed, and no direct message sent.
  for {label, changes, outcome} <- [
        {"the event is scheduled",
         %{
           status: "scheduled",
           date_poll: nil,
           schedule: %EventSchedule{
             starts_at: ~U[2099-06-13 16:00:00Z],
             ends_at: ~U[2099-06-13 19:00:00Z],
             time_zone: "Europe/Paris",
             duration_minutes: 180,
             tentative: false
           }
         }, {:not_picking_a_date, "scheduled"}},
        {"the event is cancelled", %{status: "cancelled", date_poll: nil},
         {:not_picking_a_date, "cancelled"}},
        {"another date poll replaced it", %{date_poll: @another_date_poll}, :poll_replaced}
      ] do
    test "tells nobody once #{label}" do
      stub_draw(event(unquote(Macro.escape(changes))))
      deny(Bot.ServerMock, :claim_one_time_effect, 3)

      assert NotifyPollClosed.run(ports(), request()) == {:ok, unquote(outcome)}
    end
  end

  # Bea refuses the bot's direct messages: no retry gets past it, so the
  # run goes on to the others and succeeds, saying so for the log.
  for {label, call} <- [
        {"opening the channel", :open_channel},
        {"sending the notice", :send_notice}
      ] do
    test "goes on to the other organizers, and completes the notice, when Discord refuses #{label} for one" do
      refusal = {:refused, "Cannot send messages to this user"}
      test_pid = self()
      stub_draw(event(%{organizers: [@bea, @ada]}))
      stub_channels()
      stub(Bot.DirectMessagesMock, :send_notice, fn _channel_id, _notice -> :ok end)
      refuse_bea(unquote(call), refusal)

      expect(Bot.ServerMock, :complete_one_time_effect, fn @effect ->
        send(test_pid, :completed)
        :ok
      end)

      expected_told = [{@bea.person_id, refusal}, {@ada.person_id, :sent}]

      assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, expected_told, []}}
      assert_received :completed
    end
  end

  # A run sent Ada the notice and was stopped before Bea's (killed at its
  # timeout, its bot stopped by a deploy): the run that resumes it looks in
  # each organizer's direct message channel, from a minute before the
  # notice was first claimed, and sends only the one it does not find.
  test "sends a resumed notice only to the organizers a stopped run did not reach" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_channels()

    stub(Bot.DirectMessagesMock, :read_messages_after, fn channel_id, @lookup_after ->
      {:ok, Map.fetch!(%{@ada_channel => [sent_notice()], @bea_channel => []}, channel_id)}
    end)

    expect(Bot.DirectMessagesMock, :send_notice, fn @bea_channel, _notice -> :ok end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn @effect ->
      send(test_pid, :completed)
      :ok
    end)

    expected_told = [{@ada.person_id, :sent_already}, {@bea.person_id, :sent}]

    assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, expected_told, []}}
    assert_received :completed
  end

  # Discord fails for a moment for Bea, the first organizer: Ada is told
  # all the same, then the run tries once more, whole, its claim resumed,
  # and finds Ada told already.
  test "tells the other organizers when Discord fails for one, then tries once more" do
    test_pid = self()
    stub_draw(event(%{organizers: [@bea, @ada]}))
    stub_channels()

    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, @claim_lease ->
      {:ok, if(Process.put(:claimed, true), do: {:resumed, @first_claimed_at}, else: :first)}
    end)

    stub(Bot.DirectMessagesMock, :send_notice, fn channel_id, _notice ->
      send(test_pid, {:tried, channel_id})

      if channel_id == @bea_channel and Process.put(:bea_tried, true) == nil,
        do: {:error, {:discord_unavailable, :timeout}},
        else: :ok
    end)

    stub(Bot.DirectMessagesMock, :read_messages_after, fn channel_id, @lookup_after ->
      {:ok, Map.fetch!(%{@ada_channel => [sent_notice()], @bea_channel => []}, channel_id)}
    end)

    expected_told = [{@bea.person_id, :sent}, {@ada.person_id, :sent_already}]

    assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, expected_told, []}}

    assert received_in_order(4) ==
             [{:tried, @bea_channel}, {:tried, @ada_channel}, {:tried, @bea_channel}, :nothing]
  end

  # Another run holds the notice, such as the one of a second bot of an
  # overlapping deploy, and may be sending it now: this one fails, so the
  # Event freezes and the server's retry resumes it or finds it completed,
  # as a replay does.
  for {claim, outcome} <- [
        {:held, {:error, {:claim_notice, :held}}},
        {:completed, {:ok, :told_already}}
      ] do
    test "sends nothing when the claim answers #{claim}" do
      stub_draw(event(%{}))
      stub_claim(unquote(claim))
      deny(Bot.DirectMessagesMock, :open_channel, 1)

      assert NotifyPollClosed.run(ports(), request()) == unquote(Macro.escape(outcome))
    end
  end

  # A step the server or Discord fails at keeps the notice from being
  # completed, and fails the run with the step and why, so the Event
  # freezes and the server's retry tells whoever is missing.
  for step <- [
        :read_event,
        :claim_notice,
        :open_channel,
        :read_messages,
        :send_notice,
        :complete_notice
      ] do
    test "fails with #{step} when that step fails" do
      reason = :nxdomain
      stub_draw(event(%{}))
      stub_claim({:resumed, @first_claimed_at})
      stub_channels()

      stub(Bot.DirectMessagesMock, :read_messages_after, fn _channel_id, _after_id ->
        {:ok, []}
      end)

      stub(Bot.DirectMessagesMock, :send_notice, fn _channel_id, _notice -> :ok end)
      fail(unquote(step), reason)

      assert NotifyPollClosed.run(ports(), request()) == {:error, {unquote(step), reason}}
    end
  end

  # The server no longer shows the event, so there is nothing to draw nor
  # to tell of it, now or on a retry.
  test "tells nobody of an event the server no longer shows" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    assert NotifyPollClosed.run(ports(), request()) == {:ok, :event_gone}
  end

  # A moderator deleted the post, which no other post can replace: the
  # organizers still have a date to pick.
  test "tells the organizers all the same when a moderator deleted the post" do
    stub_draw(event(%{organizers: [@ada]}))
    stub_channels()

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_message}
    end)

    expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice -> :ok end)

    assert NotifyPollClosed.run(ports(), request()) ==
             {:ok, {:told, [{@ada.person_id, :sent}], []}}
  end

  # Every organizer is a web-only Person: there is no notice to claim.
  test "claims nothing when no organizer has a Discord account" do
    stub_draw(event(%{organizers: [@cleo]}))
    deny(Bot.ServerMock, :claim_one_time_effect, 3)

    assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, [], [@cleo.person_id]}}
  end

  # The organizer wrote to the bot more than the lookup reads since the
  # notice was first claimed, in practice never: the run cannot tell
  # whether it was sent, and sends it, a notice twice being better than a
  # notice lost.
  test "sends a resumed notice again when the lookup was cut before it found it, saying so" do
    stub_draw(event(%{organizers: [@ada]}))
    stub_claim({:resumed, @first_claimed_at})
    stub_channels()
    chat = %PostMessage{id: "1578694137836795001", own?: false, content: "Hello?", footer: nil}

    stub(Bot.DirectMessagesMock, :read_messages_after, fn @ada_channel, _after_id ->
      {:ok, List.duplicate(chat, 100)}
    end)

    expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice -> :ok end)

    expected_told = [{@ada.person_id, :sent_past_cut}]

    assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, expected_told, []}}
  end

  # What the handler hands the use case of its DatePollClosed.
  defp request do
    %{
      envelope_id: @envelope_id,
      event_id: @event_id,
      event_version: @event_version,
      date_poll_id: @date_poll_id
    }
  end

  # The server answers `claim` to the run's claim of the notice.
  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, @claim_lease ->
      {:ok, claim}
    end)
  end

  defp stub_channels do
    stub(Bot.DirectMessagesMock, :open_channel, fn user_id ->
      {:ok,
       Map.fetch!(
         %{@ada.discord_user_id => @ada_channel, @bea.discord_user_id => @bea_channel},
         user_id
       )}
    end)
  end

  # `call` answers `reason` for Bea, and goes through for Ada.
  defp refuse_bea(:open_channel, reason) do
    stub(Bot.DirectMessagesMock, :open_channel, fn user_id ->
      if user_id == @bea.discord_user_id, do: {:error, reason}, else: {:ok, @ada_channel}
    end)
  end

  defp refuse_bea(:send_notice, reason) do
    stub(Bot.DirectMessagesMock, :send_notice, fn channel_id, _notice ->
      if channel_id == @bea_channel, do: {:error, reason}, else: :ok
    end)
  end

  # The notice of this domain event, as Discord gives it back once sent.
  defp sent_notice do
    notice = PollClosedNotice.notice(event(%{}), @envelope_id)

    %PostMessage{
      id: "1578694137836795001",
      own?: true,
      content: notice.content,
      footer: notice.embed.footer
    }
  end

  # `step` fails for `reason`: the read of the event once the drawing's own
  # two are done, a call to Discord, or a call to the server.
  defp fail(:read_event, reason) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 2, do: {:error, reason}, else: {:ok, event(%{})}
    end)
  end

  defp fail(:claim_notice, reason),
    do: stub(Bot.ServerMock, :claim_one_time_effect, fn _, _, _ -> {:error, reason} end)

  defp fail(:open_channel, reason),
    do: stub(Bot.DirectMessagesMock, :open_channel, fn _user_id -> {:error, reason} end)

  defp fail(:read_messages, reason),
    do: stub(Bot.DirectMessagesMock, :read_messages_after, fn _, _ -> {:error, reason} end)

  defp fail(:send_notice, reason),
    do: stub(Bot.DirectMessagesMock, :send_notice, fn _, _ -> {:error, reason} end)

  defp fail(:complete_notice, reason),
    do: stub(Bot.ServerMock, :complete_one_time_effect, fn _effect -> {:error, reason} end)

  # Every read of the event gives `event`, and the drawing of its recorded
  # post, open and already titled and tagged, goes through. The run is the
  # first to claim the notice.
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

  # The ports of a run: the mocks, a retry at once, and an attempt given
  # no time, with a deadline a minute away.
  defp ports do
    %{
      server: Bot.ServerMock,
      forums: Bot.ForumsMock,
      posts: Bot.ForumPostsMock,
      direct_messages: Bot.DirectMessagesMock,
      retry_delay: 0,
      deadline: System.monotonic_time(:millisecond) + 60_000,
      attempt_time: 0,
      claimant: @claimant,
      claim_lease: @claim_lease,
      drawn: fn _outcome -> :ok end
    }
  end

  # An event picking a date, its poll closed, with `changes`.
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
        organizers: [@ada, @bea]
      },
      changes
    )
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        tag(@picking_a_date_tag_id, "Picking a date"),
        tag(@scheduled_tag_id, "Scheduled"),
        tag("1578694137836731006", "Cancelled")
      ],
      flags: 16
    }
  end

  defp tag(id, name),
    do: %ForumTag{id: id, name: name, moderated: true, emoji_id: nil, emoji_name: nil}

  # The event's post, open, titled and tagged as the event is.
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
