defmodule ServerWeb.EventsByNameControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  # The member who types and the Discord server they type in, both fresh,
  # so no other test writes their rows.
  setup %{conn: conn} do
    {:ok,
     conn: put_api_token(conn, :bot),
     discord_user_id: unique_snowflake(),
     discord_server_id: unique_snowflake()}
  end

  @operation_id "findEventsByName"
  @now ~U[2026-12-06 12:00:00Z]

  # The bot suggests them as a member types an event's name in
  # /event view, each with the member's own status in it.
  test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events answers the events whose title contains the name, with the member's status in each",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    name = "games"
    member_id = register_person!(discord_user_id)
    board_games = publish!(discord_server_id, "Board games night")
    _picnic = publish!(discord_server_id, "Picnic by the lake")
    {:ok, _interest} = declare!(board_games.id.value, member_id)

    expected_entries = [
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
    ]

    conn = get(conn, events_path(discord_user_id, discord_server_id, name: name))

    assert json_response(conn, 200) == expected_entries
    assert_operation_response(conn, @operation_id)
  end

  # The Going, Can't make it and Withdraw buttons set the member's status, which
  # each suggestion gives as the API spec names it.
  for {status, answer} <- [
        {"going", :confirm_attendance},
        {"declined", :decline_participation},
        {"withdrawn", :withdraw_participation}
      ] do
    test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events gives a member who is #{status} their status",
         %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
      member_id = register_person!(discord_user_id)
      board_games = publish!(discord_server_id, "Board games night")
      {:ok, _interest} = declare!(board_games.id.value, member_id)
      {:ok, _answer} = answer!(unquote(answer), board_games.id.value, member_id)
      expected_statuses = [unquote(status)]

      conn = get(conn, events_path(discord_user_id, discord_server_id, name: "games"))

      assert Enum.map(json_response(conn, 200), & &1["participation_status"]) ==
               expected_statuses

      assert_operation_response(conn, @operation_id)
    end
  end

  # A member new to the bot types before their first interaction ends,
  # which registers their Person; the read registers nobody.
  test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events answers a Discord user with no Person the published events only, registering nobody",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    name = "games"
    board_games = publish!(discord_server_id, "Board games night")
    _draft = draft!(discord_server_id, register_person!(unique_snowflake()), "Board games draft")
    expected_event_ids = [board_games.id.value]

    conn = get(conn, events_path(discord_user_id, discord_server_id, name: name))

    assert Enum.map(json_response(conn, 200), & &1["event_id"]) == expected_event_ids
    assert Server.Identity.person_id_for_discord_user(discord_user_id) == {:error, :not_found}
    assert_operation_response(conn, @operation_id)
  end

  for {label, discord_user_id, discord_server_id, pointer} <- [
        {"a Discord user ID that is not a snowflake", "ada", "1100000000000000001",
         "/discord_user_id"},
        {"a Discord server ID that is not a snowflake", "80351110224678912", "0123",
         "/discord_server_id"}
      ] do
    test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events answers the 422 the API spec describes to #{label}",
         %{conn: conn} do
      expected_pointers = [unquote(pointer)]

      conn = get(conn, events_path(unquote(discord_user_id), unquote(discord_server_id), []))

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # The spec's pattern ends with `$`, which lets one trailing newline
  # through, so the controller checks each ID with the domain's rule too.
  for {label, discord_user_id, discord_server_id, pointer} <- [
        {"a Discord user ID", "80351110224678912\n", "1100000000000000001", "/discord_user_id"},
        {"a Discord server ID", "80351110224678912", "1100000000000000001\n",
         "/discord_server_id"}
      ] do
    test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events answers the 422 the API spec describes to #{label} with a trailing newline",
         %{conn: conn} do
      expected_pointers = [unquote(pointer)]

      conn = get(conn, events_path(unquote(discord_user_id), unquote(discord_server_id), []))

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # No title holds more than 100 graphemes, so no longer name can match,
  # and Postgres refuses a NUL character in text.
  for {label, name} <- [
        {"a name longer than any title", String.duplicate("a", 101)},
        {"a name holding a NUL character", "games\0"}
      ] do
    test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events answers the 422 the API spec describes to #{label}",
         %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
      expected_pointers = ["/name"]

      conn = get(conn, events_path(discord_user_id, discord_server_id, name: unquote(name)))

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # Only the bot reads Discord interactions, so only it names members by
  # their Discord ID.
  test "GET /api/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events answers 403 to a client other than the bot",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn =
      conn
      |> put_api_token(:web)
      |> get(events_path(discord_user_id, discord_server_id, []))

    assert json_response(conn, 403) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  defp events_path(discord_user_id, discord_server_id, query),
    do:
      ~p"/api/persons/discord/#{discord_user_id}/discord-servers/#{discord_server_id}/events?#{query}"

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
    draft = draft!(discord_server_id, organizer_id, title)

    {:ok, published} =
      Server.EventPlanning.publish_event(
        %{event_id: draft.id.value, acting_person_id: organizer_id},
        Server.EventPlanning.ForumChannelsStubs.WithForum,
        @now
      )

    published
  end

  defp draft!(discord_server_id, organizer_id, title) do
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

    draft
  end
end
