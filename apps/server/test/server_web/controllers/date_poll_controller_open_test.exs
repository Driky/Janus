defmodule ServerWeb.DatePollControllerOpenTest do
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

  @open_operation_id "openDatePoll"
  @get_operation_id "getDatePoll"
  @unknown_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  # Two evenings by the lake in Paris (summer time, two hours ahead of
  # UTC), voted on until the Wednesday before.
  @poll %{
    "options" => [
      %{"starts_at_local" => "2099-06-13T18:00"},
      %{"starts_at_local" => "2099-06-14T18:00"}
    ],
    "duration_minutes" => 180,
    "time_zone" => "Europe/Paris",
    "deadline_at_local" => "2099-06-10T18:00",
    "bump_every_day" => false
  }
  # The poll as everyone reads it once opened: open, nothing chosen, a
  # tally of 0, nothing leading and no ballot.
  @opened %{
    "status" => "open",
    "closed_reason" => nil,
    "deadline_at" => "2099-06-10T16:00:00Z",
    "duration_minutes" => 180,
    "time_zone" => "Europe/Paris",
    "bump_every_day" => false,
    "chosen_option_id" => nil,
    "options" => [
      %{"starts_at" => "2099-06-13T16:00:00Z", "yes_count" => 0, "if_needed_count" => 0},
      %{"starts_at" => "2099-06-14T16:00:00Z", "yes_count" => 0, "if_needed_count" => 0}
    ],
    "leader" => %{"kind" => "none"},
    "ballots" => [],
    "own_ballot" => nil
  }

  # Both clients may open a poll, neither stating a Discord server: the
  # web app for the Person of its session, the bot for the Person its
  # interaction resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/date-polls opens a poll on an organizer's call for interest for #{label}, answering it as the API spec describes, the event picking a date with no schedule",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish_call_for_interest!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      event_id = published["event_id"]

      opened =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{event_id}/date-polls", open_request(organizer_id))

      event = conn |> get(~p"/api/events/#{event_id}") |> json_response(200)

      assert {without_ids(json_response(opened, 201)), event["status"], event["schedule"],
              opened_count()} == {@opened, "picking_a_date", nil, 1}

      assert_operation_response(opened, @open_operation_id)
    end
  end

  test "POST /api/events/:event_id/date-polls keeps the bump setting bump every day",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    request = open_request(organizer_id, %{"bump_every_day" => true})

    conn = post_json(conn, ~p"/api/events/#{published["event_id"]}/date-polls", request)

    assert json_response(conn, 201)["bump_every_day"] == true
  end

  # A date option is a day and a time: lunch or dinner on the same day.
  test "POST /api/events/:event_id/date-polls takes two date options on the same day at different times",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    expected_starts = ["2099-06-13T10:00:00Z", "2099-06-13T16:00:00Z"]

    request =
      open_request(organizer_id, %{
        "options" => [
          %{"starts_at_local" => "2099-06-13T18:00"},
          %{"starts_at_local" => "2099-06-13T12:00"}
        ]
      })

    conn = post_json(conn, ~p"/api/events/#{published["event_id"]}/date-polls", request)

    assert Enum.map(json_response(conn, 201)["options"], & &1["starts_at"]) == expected_starts
  end

  # A poll holds 2 to 25 date options, a form line each.
  for {label, option_count} <- [{"the fewest, 2", 2}, {"the most, 25", 25}] do
    test "POST /api/events/:event_id/date-polls takes #{label} date options",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish_call_for_interest!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      option_count = unquote(option_count)

      options =
        for minute <- 10..(9 + option_count),
            do: %{"starts_at_local" => "2099-07-01T18:#{minute}"}

      request = open_request(organizer_id, %{"options" => options})

      conn = post_json(conn, ~p"/api/events/#{published["event_id"]}/date-polls", request)

      assert length(json_response(conn, 201)["options"]) == option_count
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "POST /api/events/:event_id/date-polls answers the 404 the API spec describes to a Person who does not organize the draft, opening no poll",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id, "call_for_interest")
    expected_body = %{"errors" => %{"detail" => "Not Found"}}

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/date-polls",
        open_request(register_person!())
      )

    assert {json_response(conn, 404), opened_count()} == {expected_body, 0}
    assert_operation_response(conn, @open_operation_id)
  end

  # Every reader sees a published event, but only its organizers open a
  # poll on it, as only they set its date.
  test "POST /api/events/:event_id/date-polls answers the 403 the API spec describes to a Person who does not organize the published event, opening no poll",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish_call_for_interest!(conn, discord_server_id)

    expected_body = %{
      "errors" => %{"detail" => "Only the event's organizers may open a date poll."}
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/date-polls",
        open_request(register_person!())
      )

    assert {json_response(conn, 403), opened_count()} == {expected_body, 0}
    assert_operation_response(conn, @open_operation_id)
  end

  # A poll is opened only on an event gauging interest, or picking a date
  # with its poll closed: the conflict names why not.
  for {label, reason, detail} <- [
        {"a draft", "not_published",
         "The event is a draft: a date poll is opened once it is published."},
        {"an event whose poll is open", "poll_already_open",
         "The event's date poll is still open: close it before opening another."},
        {"an event scheduled already", "already_scheduled",
         "The event is scheduled already: its date is fixed."},
        {"an event that took place", "already_took_place",
         "The event already took place: no date poll can be opened on it."},
        {"a cancelled event", "already_cancelled",
         "The event is cancelled: no date poll can be opened on it."}
      ] do
    test "POST /api/events/:event_id/date-polls answers the 409 the API spec describes to #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, organizer_id} = arrange!(unquote(reason), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}
      opened_before = opened_count()

      conn = post_json(conn, ~p"/api/events/#{event_id}/date-polls", open_request(organizer_id))

      assert {json_response(conn, 409), opened_count()} == {expected_body, opened_before}
      assert_operation_response(conn, @open_operation_id)
    end
  end

  # The acting Person is checked with Identity first, then the poll by
  # its rules, named as the request names it.
  for {label, acting_person, change, pointer} <- [
        {"an acting Person ID no Person has", :unknown, %{}, "/acting_person_id"},
        {"a date option before the current instant", :organizer,
         %{
           "options" => [
             %{"starts_at_local" => "2099-06-13T18:00"},
             %{"starts_at_local" => "2020-06-14T18:00"}
           ],
           "deadline_at_local" => "2020-06-10T18:00"
         }, "/options/1/starts_at_local"},
        {"a date option that repeats an earlier one", :organizer,
         %{
           "options" => [
             %{"starts_at_local" => "2099-06-13T18:00"},
             %{"starts_at_local" => "2099-06-14T18:00"},
             %{"starts_at_local" => "2099-06-13T18:00"}
           ]
         }, "/options/2/starts_at_local"},
        {"a date option at a time the zone's clocks skip", :organizer,
         %{
           "options" => [
             %{"starts_at_local" => "2099-06-13T18:00"},
             %{"starts_at_local" => "2099-03-29T02:30"}
           ],
           "deadline_at_local" => "2099-03-01T18:00"
         }, "/options/1/starts_at_local"},
        {"a time zone the server does not know", :organizer, %{"time_zone" => "Mars/Olympus"},
         "/time_zone"},
        {"a deadline before the current instant", :organizer,
         %{"deadline_at_local" => "2020-06-10T18:00"}, "/deadline_at_local"},
        {"a deadline that is not before the earliest date option", :organizer,
         %{"deadline_at_local" => "2099-06-13T18:00"}, "/deadline_at_local"}
      ] do
    test "POST /api/events/:event_id/date-polls answers the 422 the API spec describes, naming #{pointer}, to #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish_call_for_interest!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      acting_person_id = acting_person_id(unquote(acting_person), organizer_id)
      expected_pointers = [unquote(pointer)]
      request = open_request(acting_person_id, unquote(Macro.escape(change)))

      conn = post_json(conn, ~p"/api/events/#{published["event_id"]}/date-polls", request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert {Enum.map(fields, & &1["pointer"]), opened_count()} == {expected_pointers, 0}
      assert_operation_response(conn, @open_operation_id)
    end
  end

  # Anyone who may see the event reads its poll as it was opened: a
  # Person, who has no ballot yet, or a reader acting for no Person.
  for {label, reader} <- [{"a Person", :person}, {"no Person", :nobody}] do
    test "GET /api/events/:event_id/date-poll answers #{label} the poll as opened, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, _organizer_id} = arrange!("poll_already_open", conn, discord_server_id)

      conn = get(conn, ~p"/api/events/#{event_id}/date-poll", reader_query(unquote(reader)))

      assert without_ids(json_response(conn, 200)) == @opened
      assert_operation_response(conn, @get_operation_id)
    end
  end

  # A client reads the poll it was told of by its ID, and votes on and
  # picks its date options by theirs.
  test "GET /api/events/:event_id/date-poll answers the poll and the date options under the IDs the opening answered",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    event_id = published["event_id"]

    opened =
      conn
      |> post_json(~p"/api/events/#{event_id}/date-polls", open_request(organizer_id))
      |> json_response(201)

    read = conn |> get(~p"/api/events/#{event_id}/date-poll") |> json_response(200)

    assert read == opened
  end

  # An event with no poll is told apart from an event the reader may not
  # see by the 404's reason.
  for {label, arrange, reason, detail} <- [
        {"an event gauging interest, no poll ever opened", :gauging_interest, "no_poll",
         "No date poll was ever opened on the event."},
        {"a draft the reader may not see", :draft, "event_not_found", "Not Found"}
      ] do
    test "GET /api/events/:event_id/date-poll answers the 404 the API spec describes to #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      event_id = event_without_a_poll!(unquote(arrange), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}

      conn = get(conn, ~p"/api/events/#{event_id}/date-poll")

      assert json_response(conn, 404) == expected_body
      assert_operation_response(conn, @get_operation_id)
    end
  end

  test "GET /api/events/:event_id/date-poll answers the 422 the API spec describes, naming /acting_person_id, to an acting Person ID no Person has",
       %{conn: conn, discord_server_id: discord_server_id} do
    {event_id, _organizer_id} = arrange!("poll_already_open", conn, discord_server_id)
    expected_pointers = ["/acting_person_id"]

    conn =
      get(conn, ~p"/api/events/#{event_id}/date-poll", %{
        "acting_person_id" => @unknown_person_id
      })

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @get_operation_id)
  end

  defp reader_query(:person), do: %{"acting_person_id" => register_person!()}
  defp reader_query(:nobody), do: %{}

  defp event_without_a_poll!(:gauging_interest, conn, discord_server_id),
    do: publish_call_for_interest!(conn, discord_server_id)["event_id"]

  defp event_without_a_poll!(:draft, conn, discord_server_id),
    do: draft!(conn, discord_server_id, "call_for_interest")["event_id"]

  # A poll's body without what the server generates or stamps: its ID,
  # its date options' and the instant it was opened.
  defp without_ids(poll) do
    poll
    |> Map.drop(["id", "opened_at"])
    |> Map.update!("options", fn options -> Enum.map(options, &Map.delete(&1, "id")) end)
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

  # What a client sends to open a poll: the acting Person and the poll as
  # they state it, `change` replacing some of its fields.
  defp open_request(acting_person_id, change \\ %{}),
    do: @poll |> Map.merge(change) |> Map.put("acting_person_id", acting_person_id)

  # An event the conflict `reason` refuses a poll on, and its organizer.
  defp arrange!("not_published", conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id, "call_for_interest")
    {drafted["event_id"], hd(drafted["organizer_ids"])}
  end

  defp arrange!("poll_already_open", conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]

    conn
    |> post_json(~p"/api/events/#{published["event_id"]}/date-polls", open_request(organizer_id))
    |> json_response(201)

    {published["event_id"], organizer_id}
  end

  defp arrange!("already_scheduled", conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]

    request = %{
      "acting_person_id" => organizer_id,
      "schedule" => %{
        "starts_at_local" => "2099-07-03T19:30",
        "time_zone" => "Europe/Lisbon",
        "duration_minutes" => 240
      }
    }

    conn
    |> put_json(~p"/api/events/#{published["event_id"]}/date", request)
    |> json_response(200)

    {published["event_id"], organizer_id}
  end

  # The scheduler marks a scheduled event once its end passed; the test
  # stores the status directly, with the instant it took place.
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
  defp acting_person_id(:unknown, _organizer_id), do: @unknown_person_id

  # How many DatePollOpened the outbox holds.
  defp opened_count,
    do: Server.Repo.aggregate(from(row in OutboxRow, where: row.type == "DatePollOpened"), :count)

  defp register_person!(discord_user_id \\ unique_snowflake()) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
