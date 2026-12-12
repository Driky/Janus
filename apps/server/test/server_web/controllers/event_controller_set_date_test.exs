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
          "duration_minutes" => 240,
          "tentative" => false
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

  # A date is set only on a published event whose date is not fixed yet:
  # the conflict names why not.
  for {label, reason, detail} <- [
        {"a draft", "not_published",
         "The event is a draft: it gets its date by being drafted with it, and is published with it."},
        {"an event scheduled already", "already_scheduled",
         "The event is scheduled already: its date is fixed."},
        {"an event that took place", "already_took_place",
         "The event already took place: its date can no longer be set."},
        {"a cancelled event", "already_cancelled",
         "The event is cancelled: its date can no longer be set."}
      ] do
    test "PUT /api/events/:event_id/date answers the 409 the API spec describes to #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, organizer_id} = arrange!(unquote(reason), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}
      scheduled_before = scheduled_count()

      conn =
        put_json(
          conn,
          ~p"/api/events/#{event_id}/date",
          set_date_request(organizer_id, @set_date_schedule)
        )

      assert {json_response(conn, 409), scheduled_count()} == {expected_body, scheduled_before}
      assert_operation_response(conn, @set_date_operation_id)
    end
  end

  # The acting Person is checked with Identity first, then the schedule
  # by the rules of a draft's, named as the request names it.
  for {label, acting_person, schedule, pointer} <- [
        {"an acting Person ID no Person has", :unknown,
         %{
           "starts_at_local" => "2099-07-03T19:30",
           "time_zone" => "Etc/UTC",
           "duration_minutes" => 60
         }, "/acting_person_id"},
        {"a start before the current instant", :organizer,
         %{
           "starts_at_local" => "2020-07-03T19:30",
           "time_zone" => "Etc/UTC",
           "duration_minutes" => 60
         }, "/schedule/starts_at_local"},
        {"a time zone the server does not know", :organizer,
         %{
           "starts_at_local" => "2099-07-03T19:30",
           "time_zone" => "Mars/Olympus",
           "duration_minutes" => 60
         }, "/schedule/time_zone"}
      ] do
    test "PUT /api/events/:event_id/date answers the 422 the API spec describes, naming #{pointer}, to #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish_call_for_interest!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      acting_person_id = acting_person_id(unquote(acting_person), organizer_id)
      expected_pointers = [unquote(pointer)]

      conn =
        put_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/date",
          set_date_request(acting_person_id, unquote(Macro.escape(schedule)))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert {Enum.map(fields, & &1["pointer"]), scheduled_count()} == {expected_pointers, 0}
      assert_operation_response(conn, @set_date_operation_id)
    end
  end

  # A client marks a tentative date as such: a call for interest's date
  # until one of its organizers sets it, never a fixed date's.
  for {label, kind, tentative?} <- [
        {"a call for interest whose date is not set", :call_for_interest, true},
        {"a call for interest whose date was set", :date_set, false},
        {"a fixed date", :fixed_date, false}
      ] do
    test "GET /api/events/:event_id says whether the date of #{label} is tentative, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      event_id = event_of_kind!(unquote(kind), conn, discord_server_id)

      conn = get(conn, ~p"/api/events/#{event_id}")

      assert json_response(conn, 200)["schedule"]["tentative"] == unquote(tentative?)
      assert_operation_response(conn, "getEvent")
    end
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

  # A published event of the kind a test names, by its ID.
  defp event_of_kind!(:call_for_interest, conn, discord_server_id),
    do: publish_call_for_interest!(conn, discord_server_id)["event_id"]

  defp event_of_kind!(:date_set, conn, discord_server_id) do
    {event_id, _organizer_id} = arrange!("already_scheduled", conn, discord_server_id)
    event_id
  end

  defp event_of_kind!(:fixed_date, conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id, "fixed_date")

    conn
    |> post_json(
      ~p"/api/events/#{drafted["event_id"]}/publish",
      %{"acting_person_id" => hd(drafted["organizer_ids"])}
    )
    |> json_response(200)
    |> Map.fetch!("event_id")
  end

  # An event whose date the conflict `reason` refuses to set, and its
  # organizer.
  defp arrange!("not_published", conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id, "call_for_interest")
    {drafted["event_id"], hd(drafted["organizer_ids"])}
  end

  defp arrange!("already_scheduled", conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]

    conn
    |> put_json(
      ~p"/api/events/#{published["event_id"]}/date",
      set_date_request(organizer_id, @set_date_schedule)
    )
    |> json_response(200)

    {published["event_id"], organizer_id}
  end

  # The scheduler marks a scheduled event once its end passed; the test
  # stores the status directly, with the instant it took place, as the
  # story that marks it does.
  defp arrange!("already_took_place", conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    event_id = published["event_id"]

    {1, nil} =
      Server.Repo.update_all(
        from(event in Server.EventPlanning.Infrastructure.EventRecord,
          where: event.id == ^event_id
        ),
        set: [status: :took_place, took_place_at: DateTime.utc_now()]
      )

    {event_id, hd(published["organizer_ids"])}
  end

  defp arrange!("already_cancelled", conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]

    conn
    |> post_json(
      ~p"/api/events/#{published["event_id"]}/cancel",
      %{"acting_person_id" => organizer_id}
    )
    |> json_response(200)

    {published["event_id"], organizer_id}
  end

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

  # The acting Person a test names: the event's organizer, or a PersonId
  # no Person has.
  defp acting_person_id(:organizer, organizer_id), do: organizer_id
  defp acting_person_id(:unknown, _organizer_id), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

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
