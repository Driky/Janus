defmodule ServerWeb.EventControllerSetDateTest do
  use ServerWeb.ConnCase, async: true

  import Ecto.Query
  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  # Drafting asks for a forum channel in the Discord server: a Discord
  # server admin set one with /setup there. Its ID is fresh, so no other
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

  @set_date_operation_id "setDate"
  @not_found_body %{"errors" => %{"detail" => "Not Found"}}
  # 19:30 in Lisbon on July 3, 2099, is 18:30 UTC (summer time).
  @set_date_schedule %{
    "starts_at_local" => "2099-07-03T19:30",
    "time_zone" => "Europe/Lisbon",
    "duration_minutes" => 240
  }

  # Both clients may set the date, neither stating a Discord server: the
  # web app for the Person of its session, the bot for the Person its
  # interaction resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "PUT /api/events/:event_id/date sets the date of an organizer's call for interest for #{label}, answering it scheduled with its date fixed, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish_call_for_interest!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]

      expected = %{
        "status" => "scheduled",
        "schedule" => %{
          "starts_at" => "2099-07-03T18:30:00Z",
          "ends_at" => "2099-07-03T22:30:00Z",
          "time_zone" => "Europe/Lisbon",
          "duration_minutes" => 240
        }
      }

      conn =
        conn
        |> put_api_token(unquote(client))
        |> put_json(
          ~p"/api/events/#{published["event_id"]}/date",
          set_date_request(organizer_id, @set_date_schedule)
        )

      assert {Map.take(json_response(conn, 200), ["status", "schedule"]), scheduled_count()} ==
               {expected, 1}

      assert_operation_response(conn, @set_date_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "PUT /api/events/:event_id/date answers the 404 the API spec describes to a Person who does not organize the draft, setting no date",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id, "call_for_interest")
    other_person_id = register_person!()

    conn =
      put_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/date",
        set_date_request(other_person_id, @set_date_schedule)
      )

    assert {json_response(conn, 404), scheduled_count()} == {@not_found_body, 0}
    assert_operation_response(conn, @set_date_operation_id)
  end

  # Every reader sees a published event, but only its organizers set its
  # date, whatever their role in its Discord server.
  test "PUT /api/events/:event_id/date answers the 403 the API spec describes to a Person who does not organize the published event, setting no date",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish_call_for_interest!(conn, discord_server_id)
    other_person_id = register_person!()

    expected_body = %{
      "errors" => %{"detail" => "Only the event's organizers may set its date."}
    }

    conn =
      put_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/date",
        set_date_request(other_person_id, @set_date_schedule)
      )

    assert {json_response(conn, 403), scheduled_count()} == {expected_body, 0}
    assert_operation_response(conn, @set_date_operation_id)
  end

  # As the clients send it: a JSON body, said to be one.
  defp put_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(path, Jason.encode!(request))
  end

  defp post_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(request))
  end

  # What a client sends to set the date: the acting Person and the
  # schedule as they state it.
  defp set_date_request(acting_person_id, schedule),
    do: %{"acting_person_id" => acting_person_id, "schedule" => schedule}

  # A call for interest by a newly registered Person in the Discord
  # server, with a tentative date, published: it gauges interest.
  defp publish_call_for_interest!(conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id, "call_for_interest")
    [organizer_id] = drafted["organizer_ids"]

    conn
    |> post_json(
      ~p"/api/events/#{drafted["event_id"]}/publish",
      %{"acting_person_id" => organizer_id}
    )
    |> json_response(200)
  end

  # A draft in `mode` by a newly registered Person in the Discord server,
  # as the API answered it.
  defp draft!(conn, discord_server_id, mode) do
    request = %{
      "acting_person_id" => register_person!(),
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false},
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => mode,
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

  # How many EventScheduled the outbox holds.
  defp scheduled_count,
    do: Server.Repo.aggregate(from(row in OutboxRow, where: row.type == "EventScheduled"), :count)

  defp register_person!(discord_user_id \\ unique_snowflake()) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
