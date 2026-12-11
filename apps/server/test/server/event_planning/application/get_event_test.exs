defmodule Server.EventPlanning.Application.GetEventTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  test "gives an organizer their draft" do
    draft = draft!()

    result =
      GetEvent.run(EctoEventRepository, %{
        event_id: draft.id.value,
        acting_person_id: @organizer_id
      })

    assert result == {:ok, draft}
  end

  # Telling a hidden draft apart from a missing event would reveal it.
  for {label, reader} <- [
        {"a Person who does not organize it", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"a reader acting for no Person", nil}
      ] do
    test "finds no event for #{label} reading a draft" do
      draft = draft!()

      result =
        GetEvent.run(EctoEventRepository, %{
          event_id: draft.id.value,
          acting_person_id: unquote(reader)
        })

      assert result == {:error, :not_found}
    end
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  test "finds no event under a UUID of another version, which no event has" do
    uuid_v4 = "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

    result = GetEvent.run(EctoEventRepository, %{event_id: uuid_v4, acting_person_id: nil})

    assert result == {:error, :not_found}
  end

  defp draft! do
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
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    event
  end
end
