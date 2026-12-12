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
            "duration_minutes" => 180,
            "tentative" => false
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

  # The Going, Can't make it and Withdraw buttons set the reader's status, which
  # the list gives as the API spec names it.
  for {status, answer} <- [
        {"going", :confirm_attendance},
        {"declined", :decline_participation},
        {"withdrawn", :withdraw_participation}
      ] do
    test "GET /api/discord-servers/:discord_server_id/events gives a reader who is #{status} their status",
         %{conn: conn, discord_server_id: discord_server_id} do
      reader_id = register_person!(unique_snowflake())
      board_games = publish!(discord_server_id, "Board games night")
      {:ok, _interest} = declare!(board_games.id.value, reader_id)
      {:ok, _answer} = answer!(unquote(answer), board_games.id.value, reader_id)
      expected_statuses = [unquote(status)]

      conn = get(conn, events_path(discord_server_id, acting_person_id: reader_id))

      assert Enum.map(json_response(conn, 200)["events"], & &1["participation_status"]) ==
               expected_statuses

      assert_operation_response(conn, @operation_id)
    end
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

  for {label, discord_server_id, query, pointer} <- [
        {"a Discord server ID that is not a snowflake", "0123",
         [acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"], "/discord_server_id"},
        {"no acting Person ID", "1100000000000000001", [], "/acting_person_id"},
        {"an acting Person ID that is not a UUID", "1100000000000000001",
         [acting_person_id: "ada"], "/acting_person_id"},
        {"an older_than that is not a UUID", "1100000000000000001",
         [acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f", older_than: "last"],
         "/older_than"},
        {"a newer_than that is not a UUID", "1100000000000000001",
         [acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f", newer_than: "first"],
         "/newer_than"}
      ] do
    test "GET /api/discord-servers/:discord_server_id/events answers the 422 the API spec describes to #{label}",
         %{conn: conn} do
      expected_pointers = [unquote(pointer)]

      conn = get(conn, events_path(unquote(discord_server_id), unquote(query)))

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # The spec checks only that a cursor is a UUID, so the controller checks
  # it is an EventId too: a UUIDv7 in lowercase.
  for {label, side, cursor} <- [
        {"an older_than that is a UUIDv4", :older_than, "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5e"},
        {"an older_than that is an uppercase UUIDv7", :older_than,
         "0193A3B4-7C1E-7D2F-8A9B-0C1D2E3F4A5E"},
        {"a newer_than that is a UUIDv4", :newer_than, "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5e"},
        {"a newer_than that is an uppercase UUIDv7", :newer_than,
         "0193A3B4-7C1E-7D2F-8A9B-0C1D2E3F4A5E"}
      ] do
    test "GET /api/discord-servers/:discord_server_id/events answers the 422 the API spec describes to #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      reader_id = register_person!(unique_snowflake())
      expected_pointers = ["/#{unquote(side)}"]

      conn =
        get(
          conn,
          events_path(discord_server_id, [
            {:acting_person_id, reader_id},
            {unquote(side), unquote(cursor)}
          ])
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # The web app lists events for the Person of its signed-in session.
  test "GET /api/discord-servers/:discord_server_id/events answers the web app too",
       %{conn: conn, discord_server_id: discord_server_id} do
    reader_id = register_person!(unique_snowflake())
    board_games = publish!(discord_server_id, "Board games night")
    expected_event_ids = [board_games.id.value]

    conn =
      conn
      |> put_api_token(:web)
      |> get(events_path(discord_server_id, acting_person_id: reader_id))

    assert Enum.map(json_response(conn, 200)["events"], & &1["event_id"]) == expected_event_ids
    assert_operation_response(conn, @operation_id)
  end

  # The Older button carries the oldest event of the page it sits under,
  # the Newer button its newest.
  for {label, side, cursor_index, expected_index} <- [
        {"older_than the events drafted before it", :older_than, 0, 1},
        {"newer_than the events drafted after it", :newer_than, 1, 0}
      ] do
    test "GET /api/discord-servers/:discord_server_id/events answers with #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      reader_id = register_person!(unique_snowflake())
      first = publish!(discord_server_id, "Board games night")
      second = publish!(discord_server_id, "Quiz night")
      newest_first = Enum.sort_by([first.id.value, second.id.value], & &1, :desc)
      cursor = Enum.at(newest_first, unquote(cursor_index))
      expected_event_ids = [Enum.at(newest_first, unquote(expected_index))]

      conn =
        get(
          conn,
          events_path(discord_server_id, [
            {:acting_person_id, reader_id},
            {unquote(side), cursor}
          ])
        )

      assert Enum.map(json_response(conn, 200)["events"], & &1["event_id"]) ==
               expected_event_ids

      assert_operation_response(conn, @operation_id)
    end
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

  defp answer!(answer, event_id, person_id),
    do: apply(Server.EventPlanning, answer, [%{event_id: event_id, acting_person_id: person_id}])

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
