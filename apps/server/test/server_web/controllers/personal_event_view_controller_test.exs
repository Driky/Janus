defmodule ServerWeb.PersonalEventViewControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  # Drafting asks for a forum channel in the Discord server, which a
  # Discord server admin set with /setup. Its ID is fresh, so no other
  # test writes its server settings.
  setup do
    discord_server_id = unique_snowflake()

    {:ok, _settings} =
      Server.DiscordIntegration.set_forum_channel(%{
        discord_server_id: discord_server_id,
        forum_channel_id: "1578694137836732426"
      })

    {:ok, discord_server_id: discord_server_id}
  end

  @operation_id "getPersonalEventView"

  # The bot writes the roster with a mention for a Person with a Discord
  # account, their display name otherwise, so each participant comes with
  # both, in the order they joined the event.
  test "GET /api/events/:event_id/personal-view gives the event, the Person's status and the roster, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    first_discord_user_id = unique_snowflake()
    viewer_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    first_to_join = register_person!(first_discord_user_id, "Bea")
    viewer = register_person!(viewer_discord_user_id, "Ada")
    declare_interest!(conn, published["event_id"], first_to_join)
    declare_interest!(conn, published["event_id"], viewer)
    expected_event = Map.put(published, "participation_counts", %{"interested" => 2})

    expected_body = %{
      "event" => expected_event,
      "participation_status" => "interested",
      "roster" => [
        %{
          "person_id" => first_to_join,
          "display_name" => "Bea",
          "discord_user_id" => first_discord_user_id,
          "status" => "interested"
        },
        %{
          "person_id" => viewer,
          "display_name" => "Ada",
          "discord_user_id" => viewer_discord_user_id,
          "status" => "interested"
        }
      ]
    }

    conn =
      get(
        conn,
        ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  defp declare_interest!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => person_id})
    |> json_response(200)
  end

  # A draft by a newly registered Person in the Discord server, published
  # in its forum channel, as the API answered it.
  defp publish!(conn, discord_server_id) do
    acting_person_id = register_person!(unique_snowflake(), "Cy")

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    conn
    |> post_json(~p"/api/events/#{drafted["event_id"]}/publish", %{
      "acting_person_id" => acting_person_id
    })
    |> json_response(200)
  end

  # As the clients send it: a JSON body, said to be one.
  defp post_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(request))
  end

  # A draft the spec takes, as the bot sends it for a member of the Discord
  # server it names.
  defp draft_request(acting_person_id, discord_server_id) do
    %{
      "acting_person_id" => acting_person_id,
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false},
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "schedule" => %{
        "starts_at_local" => "2099-06-12T18:00",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180
      },
      "idempotency_key" => "discord-interaction:" <> unique_snowflake()
    }
  end

  # A Person, as the bot's first interaction for a member registers them,
  # and their PersonId.
  defp register_person!(discord_user_id, display_name) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: display_name
      })

    person.id.value
  end
end
