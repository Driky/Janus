defmodule ServerWeb.NewEventDefaultsControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  # The member who asks and the Discord server they act in, both fresh, so
  # no other test writes their rows.
  setup %{conn: conn} do
    {:ok,
     conn: put_api_token(conn, :bot),
     discord_user_id: unique_snowflake(),
     discord_server_id: unique_snowflake()}
  end

  @operation_id "getNewEventDefaults"

  # The bot prefills the form of a new event with it, before the member's
  # Person is resolved.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers the zone the member's Person remembers",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    time_zone = "America/New_York"
    person_id = register_person!(discord_user_id)
    :ok = Server.Identity.remember_time_zone(person_id, time_zone)
    expected_time_zone = time_zone

    conn = get(conn, defaults_path(discord_user_id, discord_server_id: discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert_operation_response(conn, @operation_id)
  end

  # A member new to the bot, or one who never drafted, gets the zone the
  # server's last event was planned in, likely theirs too.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers the zone of the Discord server's last event when the member's Person remembers none",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    time_zone = "Asia/Tokyo"

    {:ok, _event, :drafted} =
      Server.EventPlanning.draft_event(
        draft_input(discord_server_id, time_zone),
        Server.EventPlanning.ForumChannelsStubs.WithForum
      )

    expected_time_zone = time_zone

    conn = get(conn, defaults_path(discord_user_id, discord_server_id: discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert_operation_response(conn, @operation_id)
  end

  # A call for interest with no date has no zone: the zone comes from the
  # last event drafted in the Discord server that has one.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults skips a call for interest drafted last, answering the zone of the last event with one",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    time_zone = "Asia/Tokyo"

    {:ok, _fixed_date, :drafted} =
      Server.EventPlanning.draft_event(
        draft_input(discord_server_id, time_zone),
        Server.EventPlanning.ForumChannelsStubs.WithForum
      )

    {:ok, _call_for_interest, :drafted} =
      Server.EventPlanning.draft_event(
        %{draft_input(discord_server_id, time_zone) | mode: "call_for_interest", schedule: nil},
        Server.EventPlanning.ForumChannelsStubs.WithForum
      )

    expected_time_zone = time_zone

    conn = get(conn, defaults_path(discord_user_id, discord_server_id: discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert_operation_response(conn, @operation_id)
  end

  # Nothing to go on: the form starts empty, and never on UTC by default.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers no zone for a member new to a Discord server with no event, registering nobody",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    expected_time_zone = nil

    conn = get(conn, defaults_path(discord_user_id, discord_server_id: discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert Server.Identity.time_zone_for_discord_user(discord_user_id) == {:ok, nil}
    assert_operation_response(conn, @operation_id)
  end

  # Drafting is refused in a Discord server with no forum channel, so the
  # bot answers so instead of opening a form the member would fill in for
  # nothing. Outside any Discord server there is no forum channel either.
  # Each row arranges the Discord server's forum channel and where the
  # member acts (see query_for/2).
  for {label, arrangement, expected} <- [
        {"a Discord server whose forum channel a Discord server admin set", :in_server_with_forum,
         true},
        {"a Discord server with no forum channel yet", :in_server_without_forum, false},
        {"a member outside any Discord server", :outside_any_server, false}
      ] do
    test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers whether there is a forum channel to #{label}",
         %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
      expected = unquote(expected)
      query = query_for(unquote(arrangement), discord_server_id)

      conn = get(conn, defaults_path(discord_user_id, query))

      assert Map.fetch(json_response(conn, 200), "has_forum_channel") == {:ok, expected}
      assert_operation_response(conn, @operation_id)
    end
  end

  # Only the bot reads Discord interactions, so only it names members by
  # their Discord ID.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers 403 to a client other than the bot",
       %{conn: conn, discord_user_id: discord_user_id, discord_server_id: discord_server_id} do
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn =
      conn
      |> put_api_token(:web)
      |> get(defaults_path(discord_user_id, discord_server_id: discord_server_id))

    assert json_response(conn, 403) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  for {label, discord_user_id, query, pointer} <- [
        {"a Discord user ID that is not a snowflake", "ada",
         [discord_server_id: "1100000000000000001"], "/discord_user_id"},
        {"a Discord server ID that is not a snowflake", "80351110224678912",
         [discord_server_id: "0123"], "/discord_server_id"}
      ] do
    test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers the 422 the API spec describes to #{label}",
         %{conn: conn} do
      expected_pointers = [unquote(pointer)]

      conn = get(conn, defaults_path(unquote(discord_user_id), unquote(query)))

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # A draft in the Discord server by another member, new to the bot.
  defp draft_input(discord_server_id, time_zone) do
    %{
      acting_person_id: register_person!(unique_snowflake()),
      idempotency_key: "discord-interaction:1300000000000000020",
      discord_server_id: discord_server_id,
      title: "Picnic by the lake",
      description: "",
      mode: "fixed_date",
      schedule: %{starts_at_local: "2999-06-12T18:00", time_zone: time_zone, duration_minutes: 60}
    }
  end

  # The query of a member who acts in the Discord server, whose forum
  # channel a Discord server admin set, or not.
  defp query_for(:in_server_with_forum, discord_server_id) do
    set_forum_channel!(discord_server_id)
    [discord_server_id: discord_server_id]
  end

  defp query_for(:in_server_without_forum, discord_server_id),
    do: [discord_server_id: discord_server_id]

  # A member acting outside any Discord server, though the Discord server
  # has a forum channel.
  defp query_for(:outside_any_server, discord_server_id) do
    set_forum_channel!(discord_server_id)
    []
  end

  # The forum channel a Discord server admin's /setup saved for the Discord
  # server.
  defp set_forum_channel!(discord_server_id) do
    {:ok, _settings} =
      Server.DiscordIntegration.set_forum_channel(%{
        discord_server_id: discord_server_id,
        forum_channel_id: "1578694137836732426"
      })

    :ok
  end

  defp defaults_path(discord_user_id, query),
    do: ~p"/api/persons/discord/#{discord_user_id}/new-event-defaults?#{query}"

  defp register_person!(discord_user_id) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
