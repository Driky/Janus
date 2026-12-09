defmodule Server.EventPlanning.Application.CountParticipationsTest do
  use Server.DataCase, async: true

  alias Server.EventPlanning.Application.CountParticipations
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The status card shows the count; the participants of another event
  # are not this one's.
  test "counts the participants Interested in the event, and no other event's" do
    event_id = publish!("discord-interaction:1300000000000000020")
    other_event_id = publish!("discord-interaction:1300000000000000021")
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a51")
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    declare!(other_event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a53")
    expected_counts = %{interested: 2}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  # A draft takes no interest, and a published event starts with nobody.
  test "counts nobody Interested in an event nobody declared interest in" do
    event_id = publish!("discord-interaction:1300000000000000020")
    expected_counts = %{interested: 0}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  defp declare!(event_id, person_id) do
    {:ok, _participation} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  # A draft by the organizer under the key, published: Scheduled.
  defp publish!(idempotency_key) do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: idempotency_key,
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    draft.id.value
  end
end
