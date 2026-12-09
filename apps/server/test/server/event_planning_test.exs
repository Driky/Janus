defmodule Server.EventPlanningTest do
  use Server.DataCase, async: true

  alias Server.EventPlanning
  alias Server.EventPlanning.ForumChannelsStubs.WithForum

  @acting_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # How the web layer drafts, then reads the draft back for its organizer.
  # The start is far enough ahead that the clock the API reads never
  # reaches it.
  test "drafts an event and gives it back to its organizer" do
    input = %{
      acting_person_id: @acting_person_id,
      idempotency_key: "discord-interaction:1300000000000000020",
      discord_server_id: "1100000000000000001",
      title: "Picnic by the lake",
      description: "Bring something to share.",
      schedule: %{
        starts_at_local: "2999-06-12T18:00",
        time_zone: "Europe/Paris",
        duration_minutes: 180
      }
    }

    {:ok, drafted, :drafted} = EventPlanning.draft_event(input, WithForum)

    read =
      EventPlanning.get_event(%{event_id: drafted.id.value, acting_person_id: @acting_person_id})

    assert read == {:ok, drafted}
  end

  # How the web layer publishes a draft, then the bot records its post.
  test "publishes a draft and records its forum post" do
    {:ok, drafted, :drafted} =
      EventPlanning.draft_event(draft_input("picnic", "Europe/Paris"), WithForum)

    post_id = "1578694137836732500"

    {:ok, published} =
      EventPlanning.publish_event(
        %{event_id: drafted.id.value, acting_person_id: @acting_person_id},
        WithForum
      )

    {:ok, recorded} =
      EventPlanning.record_forum_post(%{event_id: published.id.value, post_id: post_id})

    assert {recorded.status, recorded.forum_post.post_id.value} == {:scheduled, post_id}
  end

  # The zone that prefills a new event's form when its organizer has none.
  test "knows no time zone of a Discord server where no event was drafted" do
    assert EventPlanning.latest_time_zone("1100000000000000001") == {:ok, nil}
  end

  test "knows the time zone of the event drafted last in a Discord server" do
    discord_server_id = "1100000000000000001"

    {:ok, _first, :drafted} =
      EventPlanning.draft_event(draft_input("first", "Europe/Paris"), WithForum)

    {:ok, _last, :drafted} =
      EventPlanning.draft_event(draft_input("last", "America/New_York"), WithForum)

    {:ok, _elsewhere, :drafted} =
      EventPlanning.draft_event(
        %{draft_input("elsewhere", "Asia/Tokyo") | discord_server_id: "1100000000000000002"},
        WithForum
      )

    assert EventPlanning.latest_time_zone(discord_server_id) == {:ok, "America/New_York"}
  end

  defp draft_input(idempotency_key, time_zone) do
    %{
      acting_person_id: @acting_person_id,
      idempotency_key: idempotency_key,
      discord_server_id: "1100000000000000001",
      title: "Picnic by the lake",
      description: "",
      schedule: %{starts_at_local: "2999-06-12T18:00", time_zone: time_zone, duration_minutes: 60}
    }
  end
end
