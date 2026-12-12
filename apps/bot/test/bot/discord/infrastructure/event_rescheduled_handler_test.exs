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

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:asked, message.embed.title, message.mentions})
      :ok
    end)

    assert EventRescheduledHandler.handle_event(event_rescheduled()) == :ok
    assert_received {:asked, "The date changed", [@interested_user_id, @was_going_user_id]}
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

  # The server answers `claim` to the run's claim of the request, which
  # names the domain event and holds it for the configured lease.
  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, _claimant, 25_000 ->
      {:ok, claim}
    end)
  end

  # The reschedule to @schedule, of Event version 7, which cleared the
  # Going of the participant @was_going_user_id is the Discord account of.
  defp event_rescheduled do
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
          starts_at: ~U[2026-12-05 18:00:00Z],
          time_zone: @schedule.time_zone,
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
