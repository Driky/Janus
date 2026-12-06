defmodule Server.EventPlanning.Application.DraftEventTest do
  use Server.DataCase, async: true

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @acting_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # Paris is on UTC+2 in June.
  test "drafts the event the request describes, its start converted to UTC with the zone's rules" do
    expected = %{
      status: :draft,
      title: "Picnic by the lake",
      description: "  Bring something to share.  ",
      starts_at: ~U[2027-06-12 16:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180,
      discord_server_id: "1100000000000000001",
      organizer_ids: [PersonId.new!(@acting_person_id)]
    }

    {:ok, event} =
      DraftEvent.run(
        EctoEventRepository,
        request(%{title: "  Picnic by the lake ", description: "  Bring something to share.  "}),
        @now
      )

    assert %{
             status: event.status,
             title: event.title.value,
             description: event.description.value,
             starts_at: event.schedule.starts_at,
             time_zone: event.schedule.time_zone.name,
             duration_minutes: event.schedule.duration.minutes,
             discord_server_id: event.discord_server_id.value,
             organizer_ids: event.organizer_ids
           } == expected

    assert EctoEventRepository.fetch(event.id) == {:ok, event}
  end

  # A draft as the web layer passes it on, with `changes` over it.
  defp request(changes \\ %{}) do
    Map.merge(
      %{
        acting_person_id: @acting_person_id,
        idempotency_key: "discord-interaction:1300000000000000020",
        discord_server_id: "1100000000000000001",
        title: "Picnic by the lake",
        description: "Bring something to share.",
        schedule: %{
          starts_at_local: "2027-06-12T18:00",
          time_zone: "Europe/Paris",
          duration_minutes: 180
        }
      },
      changes
    )
  end
end
