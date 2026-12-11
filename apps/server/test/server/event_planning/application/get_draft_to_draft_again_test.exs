defmodule Server.EventPlanning.Application.GetDraftToDraftAgainTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetDraftToDraftAgain
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  test "gives an organizer their draft to draft again from" do
    draft = draft!()

    result =
      GetDraftToDraftAgain.run(EctoEventRepository, %{
        event_id: draft.id.value,
        acting_person_id: @organizer_id
      })

    assert result == {:ok, draft}
  end

  # The draft the button is offered for: drafted while its start was
  # ahead, read back once it has passed.
  test "gives an organizer their draft whose start has passed to draft again from" do
    drafted_at = ~U[2020-01-01 00:00:00Z]
    past_start_local = "2021-06-12T18:00"
    draft = draft!(past_start_local, drafted_at)

    result =
      GetDraftToDraftAgain.run(EctoEventRepository, %{
        event_id: draft.id.value,
        acting_person_id: @organizer_id
      })

    assert result == {:ok, draft}
  end

  # Only a draft's organizers draft again from it, and telling a hidden
  # draft apart from a missing event would reveal it.
  test "finds no draft to draft again from for a Person who does not organize it" do
    draft = draft!()
    reader = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result =
      GetDraftToDraftAgain.run(EctoEventRepository, %{
        event_id: draft.id.value,
        acting_person_id: reader
      })

    assert result == {:error, :not_found}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  test "finds no draft to draft again from under a UUID of another version, which no event has" do
    uuid_v4 = "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

    result =
      GetDraftToDraftAgain.run(EctoEventRepository, %{
        event_id: uuid_v4,
        acting_person_id: @organizer_id
      })

    assert result == {:error, :not_found}
  end

  # Every reader sees a published event, so it is not hidden: the reader
  # learns it is no longer a draft, whoever organizes it.
  test "refuses a published event as no longer a draft to draft again from" do
    draft = draft!()
    reader = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
    input = %{event_id: draft.id.value, acting_person_id: @organizer_id}

    {:ok, _published} =
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input, @now)

    result =
      GetDraftToDraftAgain.run(EctoEventRepository, %{
        event_id: draft.id.value,
        acting_person_id: reader
      })

    assert result == {:error, :not_a_draft}
  end

  defp draft!(starts_at_local \\ "2027-06-12T18:00", drafted_at \\ @now) do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: starts_at_local,
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        drafted_at
      )

    event
  end
end
