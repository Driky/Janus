defmodule ServerWeb.EventRosterControllerTest do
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

  @operation_id "getEventRoster"
  @not_found_body %{"errors" => %{"detail" => "Not Found"}}

  # The bot's domain event handlers act for no Person, and mention a
  # participant with a Discord account: each comes with their Discord
  # user ID, null for a web-only Person, and their status, in the order
  # they joined the roster.
  test "GET /api/events/:event_id/roster gives the roster of a published event to a reader acting for no Person, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    first_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    first_to_join = register_person!(first_discord_user_id, "Bea")
    web_only = register_web_only_person!("Cy")
    declare_interest!(conn, published["event_id"], first_to_join)
    declare_interest!(conn, published["event_id"], web_only)
    confirm_attendance!(conn, published["event_id"], web_only)

    expected_body = %{
      "roster" => [
        %{
          "person_id" => first_to_join,
          "display_name" => "Bea",
          "discord_user_id" => first_discord_user_id,
          "status" => "interested"
        },
        %{
          "person_id" => web_only,
          "display_name" => "Cy",
          "discord_user_id" => nil,
          "status" => "going"
        }
      ]
    }

    conn = get(conn, ~p"/api/events/#{published["event_id"]}/roster")

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  defp declare_interest!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => person_id})
    |> json_response(200)
  end

  defp confirm_attendance!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/confirm-attendance", %{
      "acting_person_id" => person_id
    })
    |> json_response(200)
  end

  # A draft by a newly registered Person in the Discord server, published
  # in its forum channel, as the API answered it.
  defp publish!(conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id)

    conn
    |> post_json(~p"/api/events/#{drafted["event_id"]}/publish", %{
      "acting_person_id" => hd(drafted["organizer_ids"])
    })
    |> json_response(200)
  end

  # A draft by a newly registered Person in the Discord server, as the API
  # answered it.
  defp draft!(conn, discord_server_id) do
    request = %{
      "acting_person_id" => register_person!(unique_snowflake(), "Ada"),
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false},
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "fixed_date",
      "schedule" => %{
        "starts_at_local" => "2099-06-12T18:00",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180
      },
      "idempotency_key" => "discord-interaction:" <> unique_snowflake()
    }

    conn
    |> post_json(~p"/api/events", request)
    |> json_response(201)
  end

  defp post_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(request))
  end

  # A Person with no Discord account, as a web-only Person will be: no
  # flow registers one yet, so the test unlinks a registered Person's.
  defp register_web_only_person!(display_name) do
    import Ecto.Query

    person_id = register_person!(unique_snowflake(), display_name)

    Server.Repo.delete_all(
      from account in Server.Identity.Infrastructure.DiscordAccountRecord,
        where: account.person_id == ^person_id
    )

    person_id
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
