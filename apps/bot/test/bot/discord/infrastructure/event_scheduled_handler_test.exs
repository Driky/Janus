defmodule Bot.Discord.Infrastructure.EventScheduledHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.EventScheduledHandler
  alias Janus.Client.DomainEvents
  alias Janus.Client.EventScheduled
  alias Janus.Client.EventScheduledData
  alias Janus.Client.EventScheduledDataSchedule
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @scheduled_tag_id "1578694137836731003"
  @interested_user_id "80351110224678913"
  @effect %{effect: "confirm_request", event_id: @event_id, event_version: 7}
  # When a run first claimed the request, seconds after it occurred.
  @first_claimed_at ~U[2026-12-01 18:30:04Z]
  @schedule %EventSchedule{
    starts_at: ~U[2026-12-12 18:00:00Z],
    ends_at: ~U[2026-12-12 21:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    tentative: false
  }

  # The date is set: the post is drawn as Scheduled, then everyone
  # Interested is asked to confirm, in a reply in it.
  test "draws the post, then asks those Interested to confirm in it" do
    test_pid = self()
    stub_draw()
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:asked, message.mentions})
      :ok
    end)

    assert EventScheduledHandler.handle_event(event_scheduled()) == :ok
    assert_received {:asked, [@interested_user_id]}
  end

  # The deadline of a date poll with auto-accept on chose the date: nobody
  # did, so the stream names no Person.
  test "asks those Interested to confirm a date nobody set, its Person null in the stream" do
    test_pid = self()
    stub_draw()
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    {:ok, event_scheduled} =
      DomainEvents.decode(%{
        "id" => "0193f1a2-7b3c-7def-8123-000000000001",
        "event_id" => @event_id,
        "event_version" => 7,
        "type" => "EventScheduled",
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{
          "event_id" => @event_id,
          "person_id" => nil,
          "schedule" => %{
            "starts_at" => "2026-12-12T18:00:00Z",
            "time_zone" => "Europe/Paris",
            "duration_minutes" => 180
          }
        }
      })

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:asked, message.mentions})
      :ok
    end)

    assert EventScheduledHandler.handle_event(event_scheduled) == :ok
    assert_received {:asked, [@interested_user_id]}
  end

  # Two bots of an overlapping deploy both handle the same EventScheduled
  # live, at once. The server claims the request for one of them only (a
  # claim is one statement, as its own tests pin), which the agent stands
  # for here: the request is posted once, and the other run fails, so its
  # bot freezes the Event and the server's retry finds the request
  # completed. The held run's error line is not checked here.
  @tag :capture_log
  test "posts the request once when two runs handle the same domain event at once" do
    test_pid = self()
    stub_draw()
    claims = start_supervised!({Agent, fn -> nil end})

    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, claimant, _lease ->
      Agent.get_and_update(claims, fn
        nil -> {{:ok, :first}, claimant}
        holder -> {{:ok, :held}, holder}
      end)
    end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:asked, message.mentions})
      :ok
    end)

    runs =
      for _bot <- 1..2,
          do: Task.async(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

    results = runs |> Task.await_many() |> Enum.sort()

    assert {results, received_in_order(2)} ==
             {[:ok, {:error, {:claim_request, :held}}],
              [{:asked, [@interested_user_id]}, :nothing]}
  end

  # The stream hands every domain event to every handler. Any server or
  # Discord call fails the test, since the mocks have no expectation.
  test "leaves every other domain event alone, asking nobody" do
    roster_changed = %RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      event_id: @event_id,
      type: "RosterChanged",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %RosterChangedData{event_id: @event_id}
    }

    assert EventScheduledHandler.handle_event(roster_changed) == :ok
  end

  # Asking to confirm is a one-time effect later handlers depend on, a
  # mention of everyone Interested, and the drawing it runs first is one
  # no later domain event repairs (the tag): skipping a failure loses it
  # for good, so a failure freezes the Event.
  test "is critical" do
    assert EventScheduledHandler.critical?()
  end

  # The failure goes back to the dispatcher, which freezes the Event since
  # the handler is critical: its retry asks once Discord takes the
  # request. The log says why.
  test "returns and logs why asking to confirm failed" do
    stub_draw()
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> {:error, :missing_access} end)

    expected_line =
      "[error] Asking those Interested in event #{@event_id} to confirm its date failed: " <>
        "Discord refused at post_request: :missing_access."

    {result, log} = with_log(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

    assert {result, log =~ expected_line} == {{:error, {:post_request, :missing_access}}, true}
  end

  # Past the lookup's bound a resumed request asks everyone it did not
  # find asked: only the log can say that some may be mentioned twice,
  # so it warns, in a date set's words, naming the event and the Event
  # version, never a member.
  test "succeeds, warning that some may be mentioned twice, when the lookup for its request was cut" do
    stub_draw()
    stub_claim({:resumed, @first_claimed_at})
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, after_id ->
      next = String.to_integer(after_id)

      {:ok,
       for n <- 1..100 do
         %PostMessage{
           id: Integer.to_string(next + n),
           own?: false,
           content: "",
           footer: nil
         }
       end}
    end)

    expected_line =
      "[warning] Asked 1 Interested in event #{@event_id} to confirm its date (Event version 7) " <>
        "without telling whom a stopped run of its request asked already: the first 500 " <>
        "messages posted in its post since its request was first claimed, after the date was " <>
        "set, hold no end of them, so some may be mentioned twice, rather than the request be " <>
        "lost."

    {result, log} = with_log(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Everyone is asked: a read of the event afterwards that the server
  # refuses fails nothing, and only the log can say that a cancel
  # meanwhile may have left the post open.
  test "succeeds, warning that the event was not read again, when that read fails once everyone is asked" do
    stub_draw()
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    # The drawing reads the event twice and the request once before it
    # posts: the fourth read, after, is refused.
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 3, do: {:error, :rejected}, else: {:ok, event()}
    end)

    expected_line =
      "[warning] Posted the confirm request of event #{@event_id}, but could not read the " <>
        "event again afterwards (the server failed at read_event: :rejected)"

    {result, log} = with_log(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Another run holds the request's claim, a second bot of an overlapping
  # deploy maybe posting it right now, which every such deploy meets: the
  # run fails, so the Event freezes, and the log warns, not errs, that it
  # is frozen on purpose until that run is done or its lease ends.
  test "returns the held claim and warns that the Event is frozen on purpose" do
    stub_draw()
    stub_claim(:held)

    expected_line =
      "[warning] Asking those Interested in event #{@event_id} to confirm its date waits: " <>
        "another run holds the claim of its confirm request"

    {result, log} = with_log(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

    assert {result, log =~ expected_line} == {{:error, {:claim_request, :held}}, true}
  end

  # A post a moderator deleted can never be asked in, now or on a retry,
  # so the Event is not frozen over it: the warning names the event and
  # the post.
  test "succeeds, warning that nobody can be asked, when a moderator deleted the post" do
    stub_draw()
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message ->
      {:error, :unknown_channel}
    end)

    expected_line =
      "[warning] Asked nobody in event #{@event_id} to confirm its date: its forum post " <>
        "#{@post_id} is gone from Discord"

    {result, log} = with_log(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Nothing to ask is no failure: the reason is logged at info, naming
  # the event, never a member.
  for {label, arrange, expected_reason} <- [
        {"nobody Interested has a Discord account", :nobody,
         "nobody Interested has a Discord account"},
        {"its request asked everyone already", :asked,
         "its request asked everyone Interested already"},
        {"the event is no longer scheduled", :cancelled, "the event is cancelled"},
        {"a reschedule moved the date since", :rescheduled_since,
         "a later change set the event's date since, and asks for itself"}
      ] do
    test "succeeds, saying at info why it asked nobody, when #{label}" do
      arrange(unquote(arrange))

      expected_line =
        "[info] Asked nobody in event #{@event_id} to confirm its date: #{unquote(expected_reason)}."

      {result, log} = with_log(fn -> EventScheduledHandler.handle_event(event_scheduled()) end)

      assert {result, log =~ expected_line} == {:ok, true}
    end
  end

  # What a test arranges once the post is drawn.
  defp arrange(:nobody) do
    stub_draw()
    stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:ok, []} end)
  end

  defp arrange(:asked) do
    stub_draw()
    stub_claim({:resumed, @first_claimed_at})

    [message] =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, 7, [@interested_user_id])

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id ->
      {:ok,
       [
         %PostMessage{
           id: "1578694137836760001",
           own?: true,
           content: message.content,
           footer: message.embed.footer
         }
       ]}
    end)
  end

  # A replay of the date set, once a reschedule moved it: the
  # reschedule's own request asks for the date the event has, so this one
  # never asks for a date it no longer has.
  defp arrange(:rescheduled_since) do
    stub_draw()
    moved = %{@schedule | starts_at: ~U[2026-12-19 18:00:00Z], ends_at: ~U[2026-12-19 21:00:00Z]}

    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      {:ok, %{event() | schedule: moved, schedule_event_version: 9}}
    end)
  end

  defp arrange(:cancelled) do
    stub_draw()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      {:ok, %{event() | status: "cancelled"}}
    end)

    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
  end

  # The server answers `claim` to the run's claim of the request, which
  # names the domain event and holds it for the configured lease.
  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, _claimant, 25_000 ->
      {:ok, claim}
    end)
  end

  defp event_scheduled do
    %EventScheduled{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      event_id: @event_id,
      event_version: 7,
      type: "EventScheduled",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %EventScheduledData{
        event_id: @event_id,
        person_id: @person_id,
        schedule: %EventScheduledDataSchedule{
          starts_at: @schedule.starts_at,
          time_zone: @schedule.time_zone,
          duration_minutes: @schedule.duration_minutes
        }
      }
    }
  end

  # The event, scheduled with the date set, its post recorded, open and
  # titled and tagged as it is, and one participant Interested.
  defp stub_draw do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)
    stub_claim(:first)
    stub(Bot.ServerMock, :complete_one_time_effect, fn @effect -> :ok end)

    stub(Bot.ServerMock, :get_event_roster, fn @event_id ->
      {:ok,
       [
         %RosterParticipant{
           person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
           display_name: "Bea",
           discord_user_id: @interested_user_id,
           status: "interested"
         }
       ]}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [post()]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: @schedule,
      schedule_event_version: 7,
      discord_server_id: @guild_id,
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      organizers: []
    }
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        %ForumTag{
          id: @scheduled_tag_id,
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: "1578694137836731006",
          name: "Cancelled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end

  defp post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end
end
