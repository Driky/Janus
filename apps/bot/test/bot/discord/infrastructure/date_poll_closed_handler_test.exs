defmodule Bot.Discord.Infrastructure.DatePollClosedHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.PollClosedNotice
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.DatePollClosedHandler
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Janus.Client.DatePollClosed
  alias Janus.Client.DatePollClosedData
  alias Nostrum.Error.ApiError

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @envelope_id "0193f1a2-7b3c-7def-8123-000000000003"
  # The date the deadline chose, when it chose one.
  @chosen %EventSchedule{
    starts_at: ~U[2099-06-13 16:00:00Z],
    ends_at: ~U[2099-06-13 19:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    tentative: false
  }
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
  @cleo %EventOrganizer{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12",
    display_name: "Cleo",
    discord_user_id: nil
  }
  @ada_channel "1578694137836790001"
  @bea_channel "1578694137836790002"

  # The event stays picking a date, so its post keeps its tag and its
  # title, and is not edited; its status card says the organizers pick the
  # date where it said until when to vote, and offers no vote.
  test "redraws the post of the event whose date poll closed: its status card says it is closed and that the organizers pick the date, with nothing to vote from" do
    picking_a_date = event()
    card = StatusCard.card(picking_a_date)

    expected_steps = [{:card_redrawn, %{embed: card}}]

    expected_poll_field = %{name: "Date poll", value: "Closed: the organizers pick the date."}
    expected_controls = ["Interested", "Can't make it", "Details"]
    test_pid = self()

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, picking_a_date} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    assert DatePollClosedHandler.handle_event(date_poll_closed("organizer")) == :ok

    assert {received_in_order(1), Enum.at(card.fields, 1), Enum.map(card.controls, & &1.label)} ==
             {expected_steps, expected_poll_field, expected_controls}
  end

  # The dispatcher logs only the shape of what a handler returns, so the
  # handler logs why, with what fixes it, as an error.
  test "logs why it could not draw the post, with what fixes it, and returns the failure" do
    untagged_forum = %{forum() | available_tags: []}

    expected_line =
      "[error] Drawing the forum post of event #{@event_id}, whose date poll closed, " <>
        "failed: the forum has no Picking a date tag (someone renamed or deleted it): run " <>
        "/setup again, which puts the tags back. Meanwhile the organizer's Refresh on the " <>
        "setup card draws it."

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)

    {result, log} =
      with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("organizer")) end)

    assert {result, log =~ expected_line} == {{:error, {:tag_missing, "Picking a date"}}, true}
  end

  # Skipping a failed draw leaves the card asking for votes the server
  # refuses: an event whose organizers never act gets no later domain
  # event that would redraw it. That its failure freezes the Event is what
  # the dispatcher test below checks.
  test "says it is critical" do
    assert DatePollClosedHandler.critical?()
  end

  # A lasting cause, such as a tag renamed, heals on the server's next
  # retry once /setup is run again, so the dispatcher hands the failure on
  # for the stream to freeze the Event, rather than move past it.
  test "has the dispatcher return a critical failure naming it when the draw fails" do
    untagged_forum = %{forum() | available_tags: []}
    position = "7421-32"
    task_supervisor = start_supervised!(Task.Supervisor)

    expected_error =
      "The domain event handler Bot.Discord.Infrastructure.DatePollClosedHandler failed on " <>
        "DatePollClosed #{date_poll_closed("organizer").id} (position #{position}): " <>
        "it returned {:error, {:tag_missing, a binary}}"

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, untagged_forum} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(date_poll_closed("organizer"), position,
          handlers: [DatePollClosedHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == {:critical_failure, expected_error}
  end

  # Its deadline closed the poll with no date chosen: each organizer with a
  # Discord account is told privately, once, a one-time effect claimed on
  # the server for this domain event.
  test "sends the organizers the poll-closed notice, as it is now, when the deadline closed the poll" do
    event = %{event() | organizers: [@ada, @bea]}
    # Just past the start of the first date option.
    now = ~U[2099-06-13 16:00:01Z]
    notice = PollClosedNotice.notice(event, @envelope_id, now)
    test_pid = self()
    stub_draw(event)
    stub_channels()

    effect = %{effect: "poll_closed_notice", event_id: @event_id, event_version: 4}
    lease = 25_000

    expect(Bot.ServerMock, :claim_one_time_effect, fn ^effect, _claimant, ^lease ->
      {:ok, :first}
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn ^effect -> :ok end)

    expect(Bot.DirectMessagesMock, :send_notice, 2, fn channel_id, notice ->
      send(test_pid, {:sent, channel_id, notice})
      :ok
    end)

    assert DatePollClosedHandler.handle_event(date_poll_closed("deadline"), fn -> now end) == :ok

    assert received_in_order(2) == [
             {:sent, @ada_channel, notice},
             {:sent, @bea_channel, notice}
           ]
  end

  # An organizer who closed the poll, picked a date, set one or cancelled
  # the event knows it: the post is drawn, and nobody is told, though the
  # event still reads as picking a date when an organizer closed it.
  for reason <- ["organizer", "pick", "set_date", "cancel"] do
    test "sends no notice of a date poll closed for #{reason}" do
      stub_draw(%{event() | organizers: [@ada]})
      deny(Bot.ServerMock, :claim_one_time_effect, 3)

      assert DatePollClosedHandler.handle_event(date_poll_closed(unquote(reason))) == :ok
    end
  end

  # Nobody else can tell that an organizer was not told: the log names
  # them by PersonId alone, never by name.
  test "logs each organizer it could not tell, refused by Discord or with no Discord account" do
    blocked = %ApiError{
      status_code: 403,
      response: %{code: 50_007, message: "Cannot send messages to this user"}
    }

    stub_draw(%{event() | organizers: [@ada, @cleo]})
    stub_claim(:first)
    stub_channels()

    stub(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice ->
      {:error, {:refused, blocked}}
    end)

    expected_lines = [
      "[warning] Organizer #{@ada.person_id} of event #{@event_id} is not told that its date " <>
        "poll closed: Discord refuses the bot's direct message to them " <>
        "(#{inspect(blocked)}). They may block direct messages from the Discord server, have " <>
        "left it, or have deleted their account. The status card still says that the " <>
        "organizers pick the date.",
      "[info] Organizer #{@cleo.person_id} of event #{@event_id} is not told that its date " <>
        "poll closed: they have no Discord account, and email is not built yet."
    ]

    {result, log} =
      with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

    assert {result, Enum.reject(expected_lines, &(log =~ &1))} == {:ok, []}
    refute log =~ @ada.display_name
  end

  # A replay, or a domain event handled late, for whoever wonders why
  # nobody got a notice then.
  for {label, current_poll_id, claim, why} <- [
        {"an earlier run told the organizers", @date_poll_id, :completed,
         "a run told its organizers already"},
        {"another poll replaced it", "0193f1a2-7b3c-7def-8123-456789abcd02", :first,
         "another date poll replaced it"}
      ] do
    test "logs at info that it told nobody when #{label}" do
      event = %{event() | organizers: [@ada]}
      stub_draw(put_in(event.date_poll.date_poll_id, unquote(current_poll_id)))
      stub_claim(unquote(claim))

      expected_line =
        "[info] Nobody is told that the date poll #{@date_poll_id} of event #{@event_id} " <>
          "closed: #{unquote(why)}."

      {result, log} =
        with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

      assert {result, log =~ expected_line} == {:ok, true}
    end
  end

  # With auto-accept on, the server schedules the event as it closes the
  # poll, so the event is never read in between: the confirm request, an
  # EventScheduled's, says the date, and there is none to pick.
  test "sends nobody a notice, and says why at info, when the deadline chose the clear leader" do
    stub_draw(%{
      event()
      | organizers: [@ada],
        status: "scheduled",
        date_poll: nil,
        schedule: @chosen
    })

    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
    deny(Bot.ServerMock, :claim_one_time_effect, 3)
    deny(Bot.DirectMessagesMock, :open_channel, 1)

    expected_line =
      "[info] Nobody is told that the date poll #{@date_poll_id} of event #{@event_id} " <>
        "closed: the event is scheduled."

    {result, log} =
      with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # The second bot of every overlapping deploy meets a held claim: a
  # freeze on purpose, not an error.
  test "warns that the event is frozen on purpose when another run holds the notice" do
    expected_line =
      "[warning] Telling the organizers of event #{@event_id} that its date poll closed " <>
        "waits: another run holds the claim of its notice"

    stub_draw(%{event() | organizers: [@ada]})
    stub_claim(:held)

    {result, log} =
      with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

    assert {result, log =~ expected_line} == {{:error, {:claim_notice, :held}}, true}
  end

  test "logs why it could not tell the organizers as an error, and returns the failure" do
    expected_line =
      "[error] Telling the organizers of event #{@event_id} that its date poll closed " <>
        "failed: the direct message failed at open_channel: :nxdomain. The event is frozen until it " <>
        "succeeds; meanwhile the organizer's Refresh on the setup card draws its post."

    stub_draw(%{event() | organizers: [@ada]})
    stub_claim(:first)
    stub(Bot.DirectMessagesMock, :open_channel, fn _user_id -> {:error, :nxdomain} end)

    {result, log} =
      with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

    assert {result, log =~ expected_line} == {{:error, {:open_channel, :nxdomain}}, true}
  end

  # A lasting cause, such as a deleted tag, fails every retry: what fixes
  # it is logged, and so is how telling the organizers went, for no retry
  # sends a notice completed by this run again. The drawing's failure is
  # returned, so the Event stays frozen until the post is drawn.
  for {label, answer, expected_notice_line} <- [
        {"told", :ok, nil},
        {"refused by Discord", {:error, {:refused, :blocked}},
         "[warning] Organizer #{@ada.person_id} of event #{@event_id} is not told that its date " <>
           "poll closed: Discord refuses the bot's direct message to them (:blocked)."},
        {"not reached", {:error, :nxdomain},
         "[error] Telling the organizers of event #{@event_id} that its date poll closed " <>
           "failed: the direct message failed at send_notice: :nxdomain."}
      ] do
    test "logs and returns why it could not draw the post of a poll its deadline closed, its organizer #{label}" do
      expected_lines =
        [
          "[error] Drawing the forum post of event #{@event_id}, whose date poll closed, " <>
            "failed: the forum has no Picking a date tag (someone renamed or deleted it): run " <>
            "/setup again, which puts the tags back. Meanwhile the organizer's Refresh on the " <>
            "setup card draws it."
        ] ++ List.wrap(unquote(expected_notice_line))

      stub_draw(%{event() | organizers: [@ada]})

      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id ->
        {:ok, %{forum() | available_tags: []}}
      end)

      stub_claim(:first)
      stub_channels()

      expect(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice ->
        unquote(Macro.escape(answer))
      end)

      {result, log} =
        with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

      assert {result, Enum.reject(expected_lines, &(log =~ &1))} ==
               {{:error, {:tag_missing, "Picking a date"}}, []}
    end
  end

  # A resumed run that could not read all an organizer wrote to the bot
  # since the notice was first claimed sent it without knowing.
  test "warns that an organizer may get the notice twice when the lookup for it was cut" do
    chat = %PostMessage{id: "1578694137836795001", own?: false, content: "Hello?", footer: nil}

    expected_line =
      "[warning] Organizer #{@ada.person_id} of event #{@event_id} may be told twice that " <>
        "its date poll closed: the first 500 messages of their direct message channel since " <>
        "the notice was first claimed do not say whether a stopped run sent it, so it was " <>
        "sent, rather than lost."

    stub_draw(%{event() | organizers: [@ada]})
    stub_claim({:resumed, ~U[2026-12-06 10:00:30Z]})
    stub_channels()
    stub(Bot.DirectMessagesMock, :send_notice, fn @ada_channel, _notice -> :ok end)

    stub(Bot.DirectMessagesMock, :read_messages_after, fn @ada_channel, _after_id ->
      {:ok, List.duplicate(chat, 100)}
    end)

    {result, log} =
      with_log(fn -> DatePollClosedHandler.handle_event(date_poll_closed("deadline")) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # The stream hands every domain event to every handler.
  test "leaves every other domain event alone" do
    published = %Janus.Client.EventPublished{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      type: "EventPublished",
      occurred_at: ~U[2026-12-06 10:00:00Z],
      data: %Janus.Client.EventPublishedData{event_id: @event_id}
    }

    assert DatePollClosedHandler.handle_event(published) == :ok
  end

  # The DatePollClosed of a poll closed for `reason`.
  defp date_poll_closed(reason) do
    %DatePollClosed{
      id: @envelope_id,
      type: "DatePollClosed",
      event_id: @event_id,
      event_version: 4,
      occurred_at: ~U[2026-12-06 10:00:30Z],
      data: %DatePollClosedData{
        event_id: @event_id,
        date_poll_id: @date_poll_id,
        reason: reason
      }
    }
  end

  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn _effect, _claimant, _lease -> {:ok, claim} end)

    stub(Bot.ServerMock, :complete_one_time_effect, fn _effect -> :ok end)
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

  # Every read of the event gives `event`, and the drawing of its post goes
  # through.
  defp stub_draw(event) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: %DatePoll{
        date_poll_id: @date_poll_id,
        status: "closed",
        deadline_at: ~U[2026-12-06 10:00:00Z],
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
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end

  # The post as the opening of the poll drew it, open.
  defp open_post do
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

  defp forum do
    %Bot.Discord.Domain.Forum{
      id: @forum_id,
      guild_id: "1100000000000000001",
      permission_overwrites: [],
      available_tags: [
        %Bot.Discord.Domain.ForumTag{
          id: "1578694137836731001",
          name: "Gauging interest",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %Bot.Discord.Domain.ForumTag{
          id: @picking_a_date_tag_id,
          name: "Picking a date",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %Bot.Discord.Domain.ForumTag{
          id: "1578694137836731003",
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
