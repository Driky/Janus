defmodule ServerWeb.EventListControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  # The Discord server whose events are listed, fresh, so no other test
  # writes its rows.
  setup %{conn: conn} do
    {:ok, conn: put_api_token(conn, :bot), discord_server_id: unique_snowflake()}
  end

  @operation_id "listEvents"
  @now ~U[2026-12-06 12:00:00Z]

  # The bot shows it with /events, each event with the reader's own
  # status in it.
  test "GET /api/discord-servers/:discord_server_id/events answers the first page of the events, with the reader's status in each",
       %{conn: conn, discord_server_id: discord_server_id} do
    reader_id = register_person!(unique_snowflake())
    board_games = publish!(discord_server_id, "Board games night")
    {:ok, _interest} = declare!(board_games.id.value, reader_id)

    expected_body = %{
      "events" => [
        %{
          "event_id" => board_games.id.value,
          "title" => "Board games night",
          "status" => "scheduled",
          "mode" => "fixed_date",
          "schedule" => %{
            "starts_at" => "2027-06-12T16:00:00Z",
            "ends_at" => "2027-06-12T19:00:00Z",
            "time_zone" => "Europe/Paris",
            "duration_minutes" => 180
          },
          "participation_status" => "interested"
        }
      ],
      "has_older" => false,
      "has_newer" => false
    }

    conn = get(conn, events_path(discord_server_id, acting_person_id: reader_id))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A page lies on one side of one event: the request cannot say which.
  test "GET /api/discord-servers/:discord_server_id/events answers the 422 the API spec describes to both older_than and newer_than",
       %{conn: conn, discord_server_id: discord_server_id} do
    reader_id = register_person!(unique_snowflake())
    cursor = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
    expected_pointers = ["/newer_than"]

    conn =
      get(
        conn,
        events_path(discord_server_id,
          acting_person_id: reader_id,
          older_than: cursor,
          newer_than: cursor
        )
      )

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @operation_id)
  end

  test "GET /api/discord-servers/:discord_server_id/events answers the 422 the API spec describes to an acting Person who does not exist",
       %{conn: conn, discord_server_id: discord_server_id} do
    no_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"
    expected_pointers = ["/acting_person_id"]

    conn = get(conn, events_path(discord_server_id, acting_person_id: no_person_id))

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @operation_id)
  end

  # The spec's pattern ends with `$`, which lets one trailing newline
  # through, so the controller checks the ID with the domain's rule too.
  test "GET /api/discord-servers/:discord_server_id/events answers the 422 the API spec describes to a Discord server ID with a trailing newline",
       %{conn: conn} do
    reader_id = register_person!(unique_snowflake())
    discord_server_id = "1100000000000000001\n"
    expected_pointers = ["/discord_server_id"]

    conn = get(conn, events_path(discord_server_id, acting_person_id: reader_id))

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @operation_id)
  end

  defp events_path(discord_server_id, query),
    do: ~p"/api/discord-servers/#{discord_server_id}/events?#{query}"

  defp register_person!(discord_user_id) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end

  defp declare!(event_id, person_id),
    do: Server.EventPlanning.declare_interest(%{event_id: event_id, acting_person_id: person_id})

  # A draft by an organizer new to the bot, published in its Discord
  # server's forum channel: Scheduled.
  defp publish!(discord_server_id, title) do
    organizer_id = register_person!(unique_snowflake())

    {:ok, draft, :drafted} =
      Server.EventPlanning.draft_event(
        %{
          acting_person_id: organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: discord_server_id,
          title: title,
          description: "",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        Server.EventPlanning.ForumChannelsStubs.WithForum,
        @now
      )

    {:ok, published} =
      Server.EventPlanning.publish_event(
        %{event_id: draft.id.value, acting_person_id: organizer_id},
        Server.EventPlanning.ForumChannelsStubs.WithForum,
        @now
      )

    published
  end
end
