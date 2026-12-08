defmodule ServerWeb.DraftAgainDefaultsControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @operation_id "getDraftAgainDefaults"
  @discord_user_id "80351110224678912"

  # The bot prefills the New event form with it, before the member's
  # Person is resolved, when an organizer drafts again from a draft whose
  # start has passed. The start is left for them to type.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers the draft's title, description, duration and zone to its organizer",
       %{conn: conn} do
    organizer_id = register_person!(@discord_user_id)
    draft = draft!(organizer_id)

    expected_body = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "duration_minutes" => 150,
      "time_zone" => "Asia/Tokyo"
    }

    conn = get(conn, defaults_path(@discord_user_id, draft.id.value))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  defp draft!(organizer_id) do
    {:ok, event, :drafted} =
      Server.EventPlanning.draft_event(%{
        acting_person_id: organizer_id,
        idempotency_key: "discord-interaction:1300000000000000020",
        discord_server_id: "1100000000000000001",
        title: "Picnic by the lake",
        description: "Bring something to share.",
        schedule: %{
          starts_at_local: "2999-06-12T18:00",
          time_zone: "Asia/Tokyo",
          duration_minutes: 150
        }
      })

    event
  end

  defp defaults_path(discord_user_id, event_id),
    do: ~p"/api/persons/discord/#{discord_user_id}/events/#{event_id}/draft-again-defaults"

  defp register_person!(discord_user_id) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
