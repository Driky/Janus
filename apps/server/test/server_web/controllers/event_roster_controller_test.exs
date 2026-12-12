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
  # user ID and their status, in the order they joined the roster.
  test "GET /api/events/:event_id/roster gives the roster of a published event to a reader acting for no Person, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    first_discord_user_id = unique_snowflake()
    second_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    first_to_join = register_person!(first_discord_user_id, "Bea")
    second_to_join = register_person!(second_discord_user_id, "Cy")
    declare_interest!(conn, published["event_id"], first_to_join)
    declare_interest!(conn, published["event_id"], second_to_join)
    confirm_attendance!(conn, published["event_id"], second_to_join)

    expected_body = %{
      "roster" => [
        %{
          "person_id" => first_to_join,
          "display_name" => "Bea",
          "discord_user_id" => first_discord_user_id,
          "status" => "interested"
        },
        %{
          "person_id" => second_to_join,
          "display_name" => "Cy",
          "discord_user_id" => second_discord_user_id,
          "status" => "going"
        }
      ]
    }

    conn = get(conn, ~p"/api/events/#{published["event_id"]}/roster")

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A draft is private to its organizers, so a reader acting for no
  # Person sees none, as a missing event.
  for {label, kind} <- [{"a draft", :draft}, {"an ID no event has", :missing}] do
    test "GET /api/events/:event_id/roster answers the 404 the API spec describes to #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      event_id = event_id_of_kind(unquote(kind), conn, discord_server_id)

      conn = get(conn, ~p"/api/events/#{event_id}/roster")

      assert json_response(conn, 404) == @not_found_body
      assert_operation_response(conn, @operation_id)
    end
  end

  defp event_id_of_kind(:draft, conn, discord_server_id),
    do: draft!(conn, discord_server_id)["event_id"]

  defp event_id_of_kind(:missing, _conn, _discord_server_id),
    do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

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
