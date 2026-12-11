defmodule Server.EventPlanningTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.ForumChannelsStubs.WithForum

  @acting_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # How the web layer drafts, then reads the draft back for its organizer.
  # The start is far enough ahead that the clock the API reads never
  # reaches it.
  test "drafts an event and gives it back to its organizer" do
    input = %{
      acting_person_id: @acting_person_id,
      idempotency_key: "discord-interaction:" <> unique_snowflake(),
      discord_server_id: "1100000000000000001",
      title: "Picnic by the lake",
      description: "Bring something to share.",
      mode: "fixed_date",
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
      EventPlanning.draft_event(draft_input("Europe/Paris"), WithForum)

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

  # How the server's policy archives an event the scheduler marked as
  # took place: no Person acts.
  test "archives an event that took place, which reads back as done" do
    # The draft starts at 18:00 in Paris, 16:00 UTC, for 60 minutes.
    after_its_end = ~U[2999-06-12 17:00:01Z]
    batch_size = 100
    {:ok, drafted, :drafted} = EventPlanning.draft_event(draft_input("Europe/Paris"), WithForum)
    input = %{event_id: drafted.id.value, acting_person_id: @acting_person_id}
    {:ok, _published} = EventPlanning.publish_event(input, WithForum)
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)

    archived = EventPlanning.archive_event(%{event_id: drafted.id.value})

    {:ok, read} = EventPlanning.get_event(input)
    assert {archived, read.status} == {{:ok, :archived}, :done}
  end

  # The zone that prefills a new event's form when its organizer has none.
  test "knows no time zone of a Discord server where no event was drafted" do
    assert EventPlanning.latest_time_zone("1100000000000000001") == {:ok, nil}
  end

  test "knows the time zone of the event drafted last in a Discord server" do
    discord_server_id = "1100000000000000001"

    {:ok, _first, :drafted} =
      EventPlanning.draft_event(draft_input("Europe/Paris"), WithForum)

    {:ok, _last, :drafted} =
      EventPlanning.draft_event(draft_input("America/New_York"), WithForum)

    {:ok, _elsewhere, :drafted} =
      EventPlanning.draft_event(
        %{draft_input("Asia/Tokyo") | discord_server_id: "1100000000000000002"},
        WithForum
      )

    assert EventPlanning.latest_time_zone(discord_server_id) == {:ok, "America/New_York"}
  end

  # A draft in the zone, each one from a Discord interaction of its own.
  defp draft_input(time_zone) do
    %{
      acting_person_id: @acting_person_id,
      idempotency_key: "discord-interaction:" <> unique_snowflake(),
      discord_server_id: "1100000000000000001",
      title: "Picnic by the lake",
      description: "",
      mode: "fixed_date",
      schedule: %{starts_at_local: "2999-06-12T18:00", time_zone: time_zone, duration_minutes: 60}
    }
  end
end
