defmodule Server.EventPlanningTest do
  use Server.DataCase, async: true

  alias Server.EventPlanning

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

    {:ok, drafted} = EventPlanning.draft_event(input)

    read =
      EventPlanning.get_event(%{event_id: drafted.id.value, acting_person_id: @acting_person_id})

    assert read == {:ok, drafted}
  end

  # The zone that prefills a new event's form when its organizer has none.
  test "knows no time zone of a Discord server where no event was drafted" do
    assert EventPlanning.latest_time_zone("1100000000000000001") == {:ok, nil}
  end
end
