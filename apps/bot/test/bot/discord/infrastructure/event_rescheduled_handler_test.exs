defmodule Bot.Discord.Infrastructure.EventRescheduledHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.EventRescheduledHandler
  alias Janus.Client.EventRescheduled
  alias Janus.Client.EventRescheduledData
  alias Janus.Client.EventRescheduledDataPreviousSchedule
  alias Janus.Client.EventRescheduledDataSchedule
  alias Janus.Client.EventScheduled
  alias Janus.Client.EventScheduledData
  alias Janus.Client.EventScheduledDataSchedule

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
  # A participant whose Going the reschedule cleared: Interested again.
  @was_going_user_id "80351110224678915"
  @schedule %EventSchedule{
    starts_at: ~U[2026-12-12 18:00:00Z],
    ends_at: ~U[2026-12-12 21:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    tentative: false
  }

  # The date moved: the post is drawn with the new date, then everyone
  # Interested now, those whose Going the reschedule cleared included, is
  # asked to confirm again, in a reply that says the date changed.
  test "draws the post, then asks everyone Interested, those who were Going included, to confirm again" do
    test_pid = self()
    stub_draw()

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:drawn, message.embed.fields |> hd() |> Map.fetch!(:value)})
      :ok
    end)

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:asked, message.embed.title, message.mentions})
      :ok
    end)

    expected_when =
      "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris\n" <>
        "In your time zone: <t:1797098400:F> (<t:1797098400:R>)"

    assert EventRescheduledHandler.handle_event(event_rescheduled()) == :ok

    assert received_in_order(2) == [
             {:drawn, expected_when},
             {:asked, "The date changed", [@interested_user_id, @was_going_user_id]}
           ]
  end

  # A change of time zone alone keeps the moment those Going confirmed
  # for: the post is drawn with the zone now stated, and nobody is asked
  # again, which only the log says. A request would fail the test: no
  # message may be posted.
  test "draws the post and asks nobody again when the reschedule changed the time zone alone, at the same moment for as long" do
    test_pid = self()
    stub_draw()

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      send(test_pid, :drawn)
      :ok
    end)

    zone_alone =
      event_rescheduled(%{
        previous_starts_at: @schedule.starts_at,
        previous_time_zone: "Europe/Berlin"
      })

    expected_line =
      "[info] Asked nobody in event #{@event_id} to confirm its date: its time zone alone " <>
        "changed, at the same moment for as long, so every confirmation still holds."

    {result, log} = with_log(fn -> EventRescheduledHandler.handle_event(zone_alone) end)

    assert {result, log =~ expected_line} == {:ok, true}
    assert_received :drawn
  end

  # The stream hands every domain event to every handler: an
  # EventScheduled asks for itself, through its own handler. Any server or
  # Discord call fails the test, since the mocks have no expectation.
  test "leaves every other domain event alone, asking nobody" do
    event_scheduled = %EventScheduled{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      event_id: @event_id,
      event_version: 6,
      type: "EventScheduled",
      occurred_at: ~U[2026-12-01 18:00:00Z],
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

    assert EventRescheduledHandler.handle_event(event_scheduled) == :ok
  end

  # Asking again is a one-time effect, a mention of everyone Interested,
  # and its drawing is the only one of the new date when nobody was Going,
  # since no RosterChanged follows then: skipping a failure loses both for
  # good, so a failure freezes the Event.
  test "is critical" do
    assert EventRescheduledHandler.critical?()
  end

  # The failure goes back to the dispatcher, which freezes the Event since
  # the handler is critical. The log says why, as for a date set.
  test "returns and logs why asking to confirm again failed" do
    stub_draw()

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> {:error, :missing_access} end)

    expected_line =
      "[error] Asking those Interested in event #{@event_id} to confirm its date failed: " <>
        "Discord refused at post_request: :missing_access."

    {result, log} = with_log(fn -> EventRescheduledHandler.handle_event(event_rescheduled()) end)

    assert {result, log =~ expected_line} == {{:error, {:post_request, :missing_access}}, true}
  end

  # Another run holds the request's claim, a second bot of an overlapping
  # deploy: the Event freezes on purpose, which the log warns of.
  test "returns the held claim and warns that the Event is frozen on purpose" do
    stub_draw()
    stub_claim(:held)

    expected_line =
      "[warning] Asking those Interested in event #{@event_id} to confirm its date waits: " <>
        "another run holds the claim of its confirm request"

    {result, log} = with_log(fn -> EventRescheduledHandler.handle_event(event_rescheduled()) end)

    assert {result, log =~ expected_line} == {{:error, {:claim_request, :held}}, true}
  end

  # A replay or a retry may come long after the reschedule: nothing is
  # asked once the event is no longer scheduled, nor for a date it no
  # longer has, a later reschedule asking for itself, nor when nobody is
  # Interested. Nothing to ask is no failure, logged at info.
  for {label, arrange, expected_reason} <- [
        {"a later reschedule moved the date since", :moved_since,
         "a later change set the event's date since, and asks for itself"},
        {"the event is no longer scheduled", :cancelled, "the event is cancelled"},
        {"nobody Interested has a Discord account", :nobody,
         "nobody Interested has a Discord account"}
      ] do
    test "succeeds, saying at info why it asked nobody, when #{label}" do
      arrange(unquote(arrange))

      expected_line =
        "[info] Asked nobody in event #{@event_id} to confirm its date: #{unquote(expected_reason)}."

      {result, log} =
        with_log(fn -> EventRescheduledHandler.handle_event(event_rescheduled()) end)

      assert {result, log =~ expected_line} == {:ok, true}
    end
  end

  # A run stopped part way, resumed, whose lookup read 5 full pages of the
  # post without finding where its request ends: it asks everyone it did
  # not find asked, and the warning says so in a reschedule's words.
  test "warns, in a reschedule's words, that some may be mentioned twice when the lookup of a resumed request was cut" do
    stub_draw()
    stub_claim({:resumed, ~U[2026-12-01 18:30:04Z]})

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, after_id ->
      {:ok, chat_page_after(after_id)}
    end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    expected_line =
      "[warning] Asked 2 Interested in event #{@event_id} to confirm its date (Event version 7) " <>
        "without telling whom a stopped run of its request asked already: the first 500 " <>
        "messages posted in its post since its request was first claimed, after the date " <>
        "changed, hold no end of them, so some may be mentioned twice, rather than the " <>
        "request be lost."

    {result, log} = with_log(fn -> EventRescheduledHandler.handle_event(event_rescheduled()) end)

    assert {result, log =~ expected_line} == {:ok, true}
  end

  # Two bots of an overlapping deploy both handle the same EventRescheduled
  # live, at once: the server's claim, which the agent stands for here,
  # lets one post the request, and the other fails, freezing the Event.
  @tag :capture_log
  test "asks again once when two runs handle the same domain event at once" do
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
          do: Task.async(fn -> EventRescheduledHandler.handle_event(event_rescheduled()) end)

    results = runs |> Task.await_many() |> Enum.sort()

    assert {results, received_in_order(2)} ==
             {[:ok, {:error, {:claim_request, :held}}],
              [{:asked, [@interested_user_id, @was_going_user_id]}, :nothing]}
  end

  # What a test arranges once the post is drawn.
  defp arrange(:moved_since) do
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

  defp arrange(:nobody) do
    stub_draw()
    stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:ok, []} end)
  end

  # A full page of members' chat after the message `after_id`, none of it
  # the bot's request.
  defp chat_page_after(after_id) do
    first = String.to_integer(after_id)

    for number <- 100..1//-1 do
      %PostMessage{
        id: Integer.to_string(first + number),
        own?: false,
        content: "See you there",
        footer: nil
      }
    end
  end

  # The server answers `claim` to the run's claim of the request, which
  # names the domain event and holds it for the configured lease.
  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, _claimant, 25_000 ->
      {:ok, claim}
    end)
  end

  # The reschedule to @schedule, of Event version 7, which cleared the
  # Going of the participant @was_going_user_id is the Discord account of.
  defp event_rescheduled(previous \\ %{}) do
    previous_starts_at = Map.get(previous, :previous_starts_at, ~U[2026-12-05 18:00:00Z])
    previous_time_zone = Map.get(previous, :previous_time_zone, @schedule.time_zone)

    %EventRescheduled{
      id: "0193f1a2-7b3c-7def-8123-000000000001",
      event_id: @event_id,
      event_version: 7,
      type: "EventRescheduled",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %EventRescheduledData{
        event_id: @event_id,
        person_id: @person_id,
        schedule: %EventRescheduledDataSchedule{
          starts_at: @schedule.starts_at,
          time_zone: @schedule.time_zone,
          duration_minutes: @schedule.duration_minutes
        },
        previous_schedule: %EventRescheduledDataPreviousSchedule{
          starts_at: previous_starts_at,
          time_zone: previous_time_zone,
          duration_minutes: @schedule.duration_minutes
        },
        going_cleared_person_ids: ["01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11"]
      }
    }
  end

  # The event, scheduled with its new date, its post recorded, open and
  # titled and tagged as it is, and two participants Interested, the
  # second the one whose Going the reschedule cleared.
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
         },
         %RosterParticipant{
           person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11",
           display_name: "Cy",
           discord_user_id: @was_going_user_id,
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
