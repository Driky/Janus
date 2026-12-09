defmodule ServerWeb.NewEventDefaultsControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @operation_id "getNewEventDefaults"
  @discord_user_id "80351110224678912"
  @discord_server_id "1100000000000000001"

  # The bot prefills the form of a new event with it, before the member's
  # Person is resolved.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers the zone the member's Person remembers",
       %{conn: conn} do
    time_zone = "America/New_York"
    person_id = register_person!(@discord_user_id)
    :ok = Server.Identity.remember_time_zone(person_id, time_zone)
    expected_time_zone = time_zone

    conn = get(conn, defaults_path(@discord_user_id, discord_server_id: @discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert_operation_response(conn, @operation_id)
  end

  # A member new to the bot, or one who never drafted, gets the zone the
  # server's last event was planned in, likely theirs too.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers the zone of the Discord server's last event when the member's Person remembers none",
       %{conn: conn} do
    time_zone = "Asia/Tokyo"

    {:ok, _event, :drafted} =
      Server.EventPlanning.draft_event(
        draft_input(time_zone),
        Server.EventPlanning.ForumChannelsStubs.WithForum
      )

    expected_time_zone = time_zone

    conn = get(conn, defaults_path(@discord_user_id, discord_server_id: @discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert_operation_response(conn, @operation_id)
  end

  # Nothing to go on: the form starts empty, and never on UTC by default.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers no zone for a member new to a Discord server with no event, registering nobody",
       %{conn: conn} do
    expected_time_zone = nil

    conn = get(conn, defaults_path(@discord_user_id, discord_server_id: @discord_server_id))

    assert Map.fetch(json_response(conn, 200), "time_zone") == {:ok, expected_time_zone}
    assert Server.Identity.time_zone_for_discord_user(@discord_user_id) == {:ok, nil}
    assert_operation_response(conn, @operation_id)
  end

  # Drafting is refused in a Discord server with no forum channel, so the
  # bot answers so instead of opening a form the member would fill in for
  # nothing. Outside any Discord server there is no forum channel either.
  # Each row names the Discord servers whose forum channel is set.
  for {label, servers_with_forum, query, expected} <- [
        {"a Discord server whose forum channel a Discord server admin set", [@discord_server_id],
         [discord_server_id: @discord_server_id], true},
        {"a Discord server with no forum channel yet", [],
         [discord_server_id: @discord_server_id], false},
        {"a member outside any Discord server", [@discord_server_id], [], false}
      ] do
    test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers whether there is a forum channel to #{label}",
         %{conn: conn} do
      expected = unquote(expected)
      Enum.each(unquote(servers_with_forum), &set_forum_channel!/1)

      conn = get(conn, defaults_path(@discord_user_id, unquote(query)))

      assert Map.fetch(json_response(conn, 200), "has_forum_channel") == {:ok, expected}
      assert_operation_response(conn, @operation_id)
    end
  end

  # Only the bot reads Discord interactions, so only it names members by
  # their Discord ID.
  test "GET /api/persons/discord/:discord_user_id/new-event-defaults answers 403 to a client other than the bot",
       %{conn: conn} do
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn =
      conn
      |> put_api_token(:web)
      |> get(defaults_path(@discord_user_id, discord_server_id: @discord_server_id))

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

  defp draft_input(time_zone) do
    %{
      acting_person_id: register_person!("80351110224678913"),
      idempotency_key: "discord-interaction:1300000000000000020",
      discord_server_id: @discord_server_id,
      title: "Picnic by the lake",
      description: "",
      schedule: %{starts_at_local: "2999-06-12T18:00", time_zone: time_zone, duration_minutes: 60}
    }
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
