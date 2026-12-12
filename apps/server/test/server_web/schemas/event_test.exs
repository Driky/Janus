defmodule ServerWeb.Schemas.EventTest do
  use ExUnit.Case, async: true

  alias ServerWeb.ApiSpec

  # The lifecycle in the design, whole, so the clients never meet a status
  # the contract did not announce when a later story adds a state.
  test "the Event's status lists every state of the event lifecycle" do
    expected_statuses = [
      "draft",
      "gauging_interest",
      "picking_a_date",
      "scheduled",
      "took_place",
      "settling_up",
      "done",
      "cancelled"
    ]

    event = ApiSpec.spec().components.schemas["Event"]

    assert event.properties.status.enum == expected_statuses
  end

  # A call for interest, or an event whose date poll is open (a later
  # story), has no start yet.
  test "an Event with no start yet matches the Event schema, its schedule null" do
    event_without_start = %{
      "event_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
      "discord_server_id" => "1100000000000000001",
      "status" => "gauging_interest",
      "title" => "Picnic by the lake",
      "description" => "",
      "mode" => "call_for_interest",
      "schedule" => nil,
      "schedule_event_version" => nil,
      "place" => nil,
      "forum_post" => nil,
      "organizer_ids" => ["0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"],
      "organizers" => [
        %{
          "person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b",
          "display_name" => "Ada",
          "discord_user_id" => nil
        }
      ],
      "participation_counts" => %{"interested" => 0, "going" => 0, "declined" => 0},
      "frozen" => false
    }

    OpenApiSpex.TestAssertions.assert_schema(event_without_start, "Event", ApiSpec.spec())
  end
end
