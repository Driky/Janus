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
  # When the domain event is handled.
  @now ~U[2026-12-06 10:00:30Z]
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
  # Why a drawing fails in a forum without the tag of the event's status.
  @untagged {:tag_missing, "Picking a date"}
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

  # Cleo has no Discord account: only email, once it exists, reaches them.
  # Nothing is posted in the event post: the forum posts mock takes no
  # message.
  test "sends each organizer with a Discord account the notice, and names those with none" do
    event = event(%{organizers: [@ada, @bea, @cleo]})
    notice = PollClosedNotice.notice(event, @envelope_id, @now)
    stub_draw(event)
    stub_channels()

    expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, ^notice -> :ok end)
    expect(Bot.DirectMessagesMock, :send_notice, fn @bea_channel, ^notice -> :ok end)

    expected_told = [{@ada.person_id, :sent}, {@bea.person_id, :sent}]

    assert NotifyPollClosed.run(ports(), request()) ==
             {:ok, {:told, expected_told, [@cleo.person_id]}}
  end

  # The server, or the bot, was down past the start of the leading date:
  # the notice says what it is by the time it is sent.
  test "sends the notice as it is at the instant the domain event is handled" do
    after_the_start = ~U[2099-06-13 16:00:01Z]
    event = event(%{organizers: [@ada]})
    notice = PollClosedNotice.notice(event, @envelope_id, after_the_start)
    stub_draw(event)
    stub_channels()

    expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, ^notice -> :ok end)

    assert NotifyPollClosed.run(ports(), %{request() | now: after_the_start}) ==
             {:ok, {:told, [{@ada.person_id, :sent}], []}}
  end

  # As for every handler of an event, the post is drawn first.
  test "draws the post before it sends the notice" do
    stub_draw(event(%{organizers: [@ada]}))
    stub_channels()
    trace(Bot.ForumPostsMock, :edit_first_message, 2, :drawn)
    trace(Bot.DirectMessagesMock, :send_notice, 2, :sent)

    {:ok, _outcome} = NotifyPollClosed.run(ports(), request())

    assert received_in_order(2) == [:drawn, :sent]
  end

  # Completed, the notice is never sent again: only once every organizer
  # was tried.
  test "completes the notice once it was sent to every organizer" do
    stub_draw(event(%{organizers: [@ada, @bea]}))
    stub_channels()
    trace(Bot.DirectMessagesMock, :send_notice, 2, :sent)
    trace(Bot.ServerMock, :complete_one_time_effect, 1, :completed)

    {:ok, _outcome} = NotifyPollClosed.run(ports(), request())

    assert received_in_order(3) == [:sent, :sent, :completed]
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
  # run goes on to the others, saying so for the log.
  for {label, call} <- [
        {"opening the channel", :open_channel},
        {"sending the notice", :send_notice}
      ] do
    test "goes on to the other organizers when Discord refuses #{label} for one" do
      refusal = {:refused, "Cannot send messages to this user"}
      stub_draw(event(%{organizers: [@bea, @ada]}))
      stub_channels()
      stub(Bot.DirectMessagesMock, :send_notice, fn _channel_id, _notice -> :ok end)
      refuse_bea(unquote(call), refusal)

      expected_told = [{@bea.person_id, refusal}, {@ada.person_id, :sent}]

      assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, expected_told, []}}
    end
  end

  # A refusal leaves nobody to tell on a retry.
  test "completes the notice all the same when Discord refuses it for an organizer" do
    stub_draw(event(%{organizers: [@bea]}))
    stub_channels()
    refuse_bea(:send_notice, {:refused, "Cannot send messages to this user"})
    trace(Bot.ServerMock, :complete_one_time_effect, 1, :completed)

    {:ok, _outcome} = NotifyPollClosed.run(ports(), request())

    assert_received :completed
  end

  # A run sent Ada the notice and was stopped before Bea's (killed at its
  # timeout, its bot stopped by a deploy): the run that resumes it looks in
  # each organizer's direct message channel, from a minute before the
  # notice was first claimed, and sends only the one it does not find.
  test "sends a resumed notice only to the organizers a stopped run did not reach" do
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_channels()
    stub_sent_to_ada_alone()

    expect(Bot.DirectMessagesMock, :send_notice, fn @bea_channel, _notice -> :ok end)

    expected_told = [{@ada.person_id, :sent_already}, {@bea.person_id, :sent}]

    assert NotifyPollClosed.run(ports(), request()) == {:ok, {:told, expected_told, []}}
  end

  # The stopped run told everyone, and did not get to complete it.
  test "completes a resumed notice it finds sent to every organizer" do
    stub_draw(event(%{organizers: [@ada]}))
    stub_claim({:resumed, @first_claimed_at})
    stub_channels()
    stub_sent_to_ada_alone()
    trace(Bot.ServerMock, :complete_one_time_effect, 1, :completed)

    {:ok, _outcome} = NotifyPollClosed.run(ports(), request())

    assert_received :completed
  end

  # Discord fails for Bea, the first organizer, with a failure a retry
  # within the run would not get past: Ada need not wait for the server's.
  test "sends the other organizers the notice when it failed for one" do
    failure = :nxdomain
    stub_draw(event(%{organizers: [@bea, @ada]}))
    stub_channels()

    expect(Bot.DirectMessagesMock, :send_notice, fn @bea_channel, _notice ->
      {:error, failure}
    end)

    expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice -> :ok end)

    assert NotifyPollClosed.run(ports(), request()) == {:error, {:send_notice, failure}}
  end

  # The run's own second claim of the notice resumes the first.
  test "tries the notice once more after a failure that may pass" do
    stub_draw(event(%{organizers: [@bea]}))
    stub_channels()
    stub_sent_to_ada_alone()

    expect(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, _lease ->
      {:ok, :first}
    end)

    expect(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, _lease ->
      {:ok, {:resumed, @first_claimed_at}}
    end)

    expect(Bot.DirectMessagesMock, :send_notice, fn @bea_channel, _notice ->
      {:error, {:discord_unavailable, :timeout}}
    end)

    expect(Bot.DirectMessagesMock, :send_notice, fn @bea_channel, _notice -> :ok end)

    assert NotifyPollClosed.run(ports(), request()) ==
             {:ok, {:told, [{@bea.person_id, :sent}], []}}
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

  # Someone deleted the forum's Picking a date tag, which fails every
  # drawing until /setup runs again: the organizers have a date to pick
  # meanwhile, and the notice has a post to link to. The run still fails,
  # so the post is drawn by a retry.
  test "tells the organizers once, then fails with the drawing's failure, when the recorded post cannot be drawn" do
    stub_draw(event(%{organizers: [@ada]}))
    stub_channels()
    stub_untagged_forum()

    # The run, then the server's retry of it.
    expect(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, _lease ->
      {:ok, :first}
    end)

    expect(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, _lease ->
      {:ok, :completed}
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn @effect -> :ok end)
    expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice -> :ok end)

    assert {NotifyPollClosed.run(ports(), request()), NotifyPollClosed.run(ports(), request())} ==
             {{:error, {:not_drawn, @untagged, {:ok, {:told, [{@ada.person_id, :sent}], []}}}},
              {:error, {:not_drawn, @untagged, {:ok, :told_already}}}}
  end

  # The notice failed too: the run says both.
  test "fails with both failures when neither the drawing nor the notice goes through" do
    stub_draw(event(%{organizers: [@ada]}))
    stub_channels()
    stub_untagged_forum()
    stub(Bot.DirectMessagesMock, :send_notice, fn _channel_id, _notice -> {:error, :nxdomain} end)

    assert NotifyPollClosed.run(ports(), request()) ==
             {:error, {:not_drawn, @untagged, {:error, {:send_notice, :nxdomain}}}}
  end

  # The notice links to the event post. With none recorded, the retry that
  # draws it tells the organizers, so nothing is claimed.
  test "tells nobody yet when the post could be neither drawn nor recorded" do
    stub_draw(event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}}))
    stub_untagged_forum()
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    deny(Bot.ServerMock, :claim_one_time_effect, 3)

    assert NotifyPollClosed.run(ports(), request()) ==
             {:error, {:not_drawn, @untagged, {:error, :no_post_recorded}}}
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

  # The forum lacks the tag of the event's status: no drawing goes through.
  defp stub_untagged_forum do
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, %{forum() | available_tags: []}} end)
  end

  # What the handler hands the use case of its DatePollClosed.
  defp request do
    %{
      envelope_id: @envelope_id,
      event_id: @event_id,
      event_version: @event_version,
      date_poll_id: @date_poll_id,
      now: @now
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

  # Each organizer's direct message channel as a stopped run left it, Ada
  # alone having got the notice.
  defp stub_sent_to_ada_alone do
    stub(Bot.DirectMessagesMock, :read_messages_after, fn channel_id, @lookup_after ->
      {:ok, Map.fetch!(%{@ada_channel => [sent_notice()], @bea_channel => []}, channel_id)}
    end)
  end

  # `function` of `mock` goes through, and tells the test `message`.
  defp trace(mock, function, arity, message) do
    test_pid = self()

    stub(
      mock,
      function,
      case arity do
        1 -> fn _argument -> traced(test_pid, message) end
        2 -> fn _first, _second -> traced(test_pid, message) end
      end
    )
  end

  defp traced(test_pid, message) do
    send(test_pid, message)
    :ok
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
    notice = PollClosedNotice.notice(event(%{}), @envelope_id, @now)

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
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, reason} end)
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
