defmodule Server.EventPlanning.Application.GetPersonalEventViewTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetPersonalEventView
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @viewer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @first_to_join_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"

  # The first to join sorts after the viewer by PersonId, so only the
  # order they joined in puts them first.
  test "gives the Person the event, their participation and the roster, in the order its participants joined it" do
    published = publish!()
    {:ok, first_to_join} = declare(published.id.value, @first_to_join_id)
    {:ok, viewer} = declare(published.id.value, @viewer_id)

    expected_view = %{
      event: published,
      participation: viewer,
      roster: [first_to_join, viewer]
    }

    result = view(published.id.value, @viewer_id)

    assert result == {:ok, expected_view}
  end

  defp view(event_id, person_id) do
    GetPersonalEventView.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp declare(event_id, person_id) do
    DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  # A draft by the organizer, published in its Discord server's forum
  # channel: Scheduled.
  defp publish! do
    draft = draft!()

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  # A draft by the organizer, private to them.
  defp draft! do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    draft
  end
end
