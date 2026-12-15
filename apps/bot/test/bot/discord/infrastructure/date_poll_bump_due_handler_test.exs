defmodule Bot.Discord.Infrastructure.DatePollBumpDueHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PollBump
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.DatePollBumpDueHandler
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Janus.Client.DatePollBumpDue
  alias Janus.Client.DatePollBumpDueData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 4
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  # On the roster, with no ballot yet.
  @bea %RosterParticipant{
    person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11",
    display_name: "Bea",
    discord_user_id: "80351110224678912",
    status: "interested"
  }

  # A one-time effect claimed on the server for this domain event.
  test "posts the bump in the event post for who has not voted" do
    event = event()
    lease = 25_000
    effect = %{effect: "poll_bump", event_id: @event_id, event_version: @event_version}
    test_pid = self()
    stub_draw(event)
    stub_roster([@bea])

    expect(Bot.ServerMock, :claim_one_time_effect, fn ^effect, _claimant, ^lease ->
      {:ok, :first}
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn ^effect -> :ok end)

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message})
      :ok
    end)

    expected =
      PollBump.messages(@event_id, event.date_poll, @event_version, [@bea.discord_user_id])

    assert handle(bump_due()) == :ok
    assert received_in_order(1) == Enum.map(expected, &{:posted, &1})
  end

  # A mention is a one-time effect no later domain event repeats, so the
  # dispatcher hands a failure on for the stream to freeze the Event.
  test "has the dispatcher return a critical failure when the bump cannot be posted" do
    position = "7421-32"
    task_supervisor = start_supervised!(Task.Supervisor)
    stub_draw(event())
    stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:error, :rejected} end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(bump_due(DateTime.utc_now()), position,
          handlers: [DatePollBumpDueHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert {:critical_failure, _error} = result
  end

  test "logs why it could not post the bump as an error, and returns the failure" do
    expected_line =
      "[error] Posting the bump of the date poll of event #{@event_id} failed: the server " <>
        "failed at read_roster: :rejected. The event is frozen until it succeeds; meanwhile " <>
        "the organizer's Refresh on the setup card draws its post."

    stub_draw(event())
    stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:error, :rejected} end)

    {result, log} = with_log(fn -> handle(bump_due()) end)

    assert {result, log =~ expected_line} == {{:error, {:read_roster, :rejected}}, true}
  end

  # The second bot of every overlapping deploy meets a held claim: a
  # freeze on purpose, not an error.
  test "warns that the event is frozen on purpose when another run holds the bump" do
    expected_line =
      "[warning] Posting the bump of the date poll of event #{@event_id} waits: another run " <>
        "holds the claim of its bump"

    stub_draw(event())
    stub_roster([@bea])
    stub_claim(:held)

    {result, log} = with_log(fn -> handle(bump_due()) end)

    assert {result, log =~ expected_line} == {{:error, {:claim_bump, :held}}, true}
  end

  # For whoever wonders why no bump came then.
  for {label, changes, roster, claim, why} <- [
        {"everyone has voted", %{}, [], :first, "everyone on the roster has voted"},
        {"nobody left has a Discord account", %{}, [%{@bea | discord_user_id: nil}], :first,
         "nobody who has not voted has a Discord account"},
        {"a run posted it already", %{}, [@bea], :completed, "a run posted it already"},
        {"the poll is closed", %{status: "closed"}, [@bea], :first, "the poll is closed"},
        {"another poll replaced it", %{date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd02"},
         [@bea], :first, "another date poll replaced it"}
      ] do
    test "posts nothing, saying why at info, when #{label}" do
      event = event()
      changes = unquote(Macro.escape(changes))
      stub_draw(%{event | date_poll: struct!(event.date_poll, changes)})
      stub_roster(unquote(Macro.escape(roster)))
      stub_claim(unquote(claim))
      deny(Bot.ForumPostsMock, :post_message, 2)

      expected_line =
        "[info] No bump is posted for the date poll #{@date_poll_id} of event #{@event_id}: " <>
          "#{unquote(why)}."

      {result, log} = with_log(fn -> handle(bump_due()) end)

      assert {result, log =~ expected_line} == {:ok, true}
    end
  end

  test "posts nothing, saying why at info, once the event is scheduled" do
    stub_draw(%{event() | status: "scheduled", date_poll: nil})

    expected_line =
      "[info] No bump is posted for the date poll #{@date_poll_id} of event #{@event_id}: " <>
        "the event is scheduled."

    {result, log} = with_log(fn -> handle(bump_due()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Nobody can be mentioned in it, now or on a retry.
  test "warns, failing nothing, when a moderator deleted the post" do
    stub_draw(event())

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_message}
    end)

    expected_line =
      "[warning] No bump is posted for the date poll #{@date_poll_id} of event #{@event_id}: " <>
        "its forum post #{@post_id} is gone from Discord"

    {result, log} = with_log(fn -> handle(bump_due()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  test "warns that some may be mentioned twice when the lookup for a stopped run's bump was cut" do
    chat = %PostMessage{id: "1578694137836795001", own?: false, content: "Hello?", footer: nil}
    stub_draw(event())
    stub_roster([@bea])
    stub_claim({:resumed, ~U[2026-12-06 10:00:30Z]})
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id ->
      {:ok, List.duplicate(chat, 100)}
    end)

    expected_line =
      "[warning] The bump of the date poll of event #{@event_id} (Event version " <>
        "#{@event_version}) may mention some of 1 twice: the first 500 messages posted in " <>
        "its post since the bump was first claimed do not say whom a stopped run mentioned"

    {result, log} = with_log(fn -> handle(bump_due()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # The bump is posted: only whether a cancel meanwhile needs the post
  # closed again is left unchecked.
  test "warns, failing nothing, when the event cannot be read again once the bump is posted" do
    stub_draw(event())
    stub_roster([@bea])
    stub_claim(:first)
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    # The drawing reads the event twice and the bump once before it posts:
    # the reads after those three fail.
    expect(Bot.ServerMock, :get_event, 3, fn @event_id, nil -> {:ok, event()} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :rejected} end)

    expected_line =
      "[warning] Posted the bump of event #{@event_id}, but could not read the event again"

    {result, log} = with_log(fn -> handle(bump_due()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # It waited in the stream, the bot down or the Event frozen: the next
  # bump may be close, so this one is let go. No mock is set to answer:
  # the post is not drawn, and nothing is claimed.
  test "posts nothing, saying why at info, for a bump recorded more than an hour ago" do
    over_an_hour_later = ~U[2026-12-06 11:00:30.000001Z]

    expected_line =
      "[info] No bump is posted for the date poll #{@date_poll_id} of event #{@event_id}: " <>
        "it was recorded more than an hour ago."

    {result, log} = with_log(fn -> handle(bump_due(), over_an_hour_later) end)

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

    assert DatePollBumpDueHandler.handle_event(published) == :ok
  end

  # Handles `bump_due` at `now`, by default a minute after it was recorded.
  defp handle(bump_due, now \\ ~U[2026-12-06 10:01:30Z]),
    do: DatePollBumpDueHandler.handle_event(bump_due, fn -> now end)

  defp bump_due(occurred_at \\ ~U[2026-12-06 10:00:30Z]) do
    %DatePollBumpDue{
      id: "0193f1a2-7b3c-7def-8123-000000000003",
      type: "DatePollBumpDue",
      event_id: @event_id,
      event_version: @event_version,
      occurred_at: occurred_at,
      data: %DatePollBumpDueData{event_id: @event_id, date_poll_id: @date_poll_id}
    }
  end

  defp stub_roster(roster),
    do: stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:ok, roster} end)

  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn _effect, _claimant, _lease -> {:ok, claim} end)

    stub(Bot.ServerMock, :complete_one_time_effect, fn _effect -> :ok end)
  end

  # Every read of the event gives `event`, and the drawing of its recorded
  # post, open and already titled, goes through.
  defp stub_draw(event) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open_post()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: %DatePoll{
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
            yes_count: 0,
            if_needed_count: 0
          }
        ]
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      organizers: []
    }
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: "1100000000000000001",
      permission_overwrites: [],
      available_tags:
        for {id, name} <- [
              {@picking_a_date_tag_id, "Picking a date"},
              {"1578694137836731003", "Scheduled"}
            ] do
          %ForumTag{id: id, name: name, moderated: true, emoji_id: nil, emoji_name: nil}
        end,
      flags: 16
    }
  end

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
end
