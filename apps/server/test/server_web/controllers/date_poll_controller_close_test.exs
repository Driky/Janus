defmodule ServerWeb.DatePollControllerCloseTest do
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

  @operation_id "closeDatePoll"
  @unknown_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @unknown_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  # Two evenings by the lake in Paris, voted on until the Wednesday before.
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

  # Both clients close for a Person: the web app for the Person of its
  # session, the bot for the Person its interaction resolved. No date is
  # chosen, so the event stays picking a date.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/date-poll/close closes the open poll of an organizer's event for #{label}, recording DatePollClosed, and answers it closed, the event still picking a date",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, organizer_id: organizer_id, poll_id: poll_id} =
        picking!(conn, discord_server_id)

      expected_recorded = [
        %{"event_id" => event_id, "date_poll_id" => poll_id, "reason" => "organizer"}
      ]

      closed =
        conn
        |> put_api_token(unquote(client))
        |> close(event_id, organizer_id, poll_id)

      body = json_response(closed, 200)

      assert {body["id"], body["status"], body["closed_reason"], body["chosen_option_id"],
              status(conn, event_id), recorded_closes()} ==
               {poll_id, "closed", "organizer", nil, "picking_a_date", expected_recorded}

      assert_operation_response(closed, @operation_id)
    end
  end

  # A card drawn before the first click, or a second click on it.
  test "POST /api/events/:event_id/date-poll/close answers a poll closed already as it is, recording nothing more",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, organizer_id: organizer_id, poll_id: poll_id} =
      picking!(conn, discord_server_id)

    first = conn |> close(event_id, organizer_id, poll_id) |> json_response(200)

    again = close(conn, event_id, organizer_id, poll_id)

    assert {json_response(again, 200), length(recorded_closes())} == {first, 1}
    assert_operation_response(again, @operation_id)
  end

  # Closing freezes which ballots count: a voter who leaves the roster
  # afterwards keeps theirs counted, and nobody votes any more.
  test "POST /api/events/:event_id/date-poll/close ends the vote: a ballot is refused afterwards, and the tally stays as it was, whoever leaves the roster",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{
      event_id: event_id,
      organizer_id: organizer_id,
      poll_id: poll_id,
      options: [saturday, sunday]
    } = picking!(conn, discord_server_id)

    voter = register_person!()

    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => voter})
    |> json_response(200)

    conn |> vote(event_id, voter, [{saturday, "yes"}, {sunday, "no"}]) |> json_response(200)
    closed = conn |> close(event_id, organizer_id, poll_id) |> json_response(200)

    refused = vote(conn, event_id, voter, [{saturday, "no"}, {sunday, "yes"}])

    conn
    |> post_json(~p"/api/events/#{event_id}/withdraw", %{"acting_person_id" => voter})
    |> json_response(200)

    expected_leader = %{"kind" => "clear_leader", "option_id" => saturday}

    assert {json_response(refused, 409)["errors"]["reason"], closed["leader"],
            read(conn, event_id)["leader"]} == {"poll_closed", expected_leader, expected_leader}
  end

  # Every reader sees a published event, but only its organizers close its
  # poll, as only they set its date.
  test "POST /api/events/:event_id/date-poll/close answers the 403 the API spec describes to a Person who does not organize the event, leaving the poll open",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, poll_id: poll_id} = picking!(conn, discord_server_id)

    expected_body = %{
      "errors" => %{"detail" => "Only the event's organizers may close its date poll."}
    }

    refused = close(conn, event_id, register_person!(), poll_id)

    assert {json_response(refused, 403), read(conn, event_id)["status"], recorded_closes()} ==
             {expected_body, "open", []}

    assert_operation_response(refused, @operation_id)
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  for {label, arrange} <- [
        {"no event has", :missing},
        {"names a draft the Person does not organize", :draft}
      ] do
    test "POST /api/events/:event_id/date-poll/close answers the 404 the API spec describes to an ID that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      event_id = event_id(unquote(arrange), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => "Not Found"}}

      refused = close(conn, event_id, register_person!(), @unknown_poll_id)

      assert json_response(refused, 404) == expected_body
      assert_operation_response(refused, @operation_id)
    end
  end

  for {label, reason, detail} <- [
        {"a draft", "not_published", "The event is a draft: it has no date poll to close."},
        {"an event gauging interest with no poll", "no_poll",
         "No date poll was ever opened on the event."}
      ] do
    test "POST /api/events/:event_id/date-poll/close answers an organizer the 409 the API spec describes for #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      event = arrange!(unquote(reason), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}

      refused = close(conn, event["event_id"], hd(event["organizer_ids"]), @unknown_poll_id)

      assert {json_response(refused, 409), recorded_closes()} == {expected_body, []}
      assert_operation_response(refused, @operation_id)
    end
  end

  # A card drawn for a poll that closed, clicked once another was opened: a
  # poll closes for good, so the one the organizer did not see stays open.
  test "POST /api/events/:event_id/date-poll/close answers the 409 the API spec describes for a poll replaced since, leaving the new one open",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, organizer_id: organizer_id, poll_id: replaced_id} =
      picking!(conn, discord_server_id)

    conn |> close(event_id, organizer_id, replaced_id) |> json_response(200)
    %{"id" => current_id} = open!(conn, event_id, organizer_id)

    expected_body = %{
      "errors" => %{
        "detail" => "The date poll to close is not the event's current one.",
        "reason" => "poll_changed"
      }
    }

    refused = close(conn, event_id, organizer_id, replaced_id)
    current = read(conn, event_id)

    assert {json_response(refused, 409), current["id"], current["status"],
            length(recorded_closes())} == {expected_body, current_id, "open", 1}

    assert_operation_response(refused, @operation_id)
  end

  test "POST /api/events/:event_id/date-poll/close answers the 422 the API spec describes, naming /acting_person_id, to an acting Person ID no Person has",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, poll_id: poll_id} = picking!(conn, discord_server_id)

    refused = close(conn, event_id, @unknown_person_id, poll_id)

    assert for(field <- json_response(refused, 422)["errors"]["fields"], do: field["pointer"]) ==
             ["/acting_person_id"]

    assert_operation_response(refused, @operation_id)
  end

  defp close(conn, event_id, acting_person_id, date_poll_id),
    do:
      post_json(conn, ~p"/api/events/#{event_id}/date-poll/close", %{
        "acting_person_id" => acting_person_id,
        "date_poll_id" => date_poll_id
      })

  defp vote(conn, event_id, voter, answers) do
    request = %{
      "acting_person_id" => voter,
      "answers" =>
        for({option_id, answer} <- answers, do: %{"option_id" => option_id, "answer" => answer})
    }

    conn
    |> put_req_header("content-type", "application/json")
    |> put(~p"/api/events/#{event_id}/date-poll/ballot", Jason.encode!(request))
  end

  defp status(conn, event_id),
    do: (conn |> get(~p"/api/events/#{event_id}") |> json_response(200))["status"]

  defp read(conn, event_id),
    do: conn |> get(~p"/api/events/#{event_id}/date-poll") |> json_response(200)

  defp event_id(:missing, _conn, _discord_server_id), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:draft, conn, discord_server_id), do: draft!(conn, discord_server_id)["event_id"]

  # An event the conflict `reason` refuses a close on.
  defp arrange!("not_published", conn, discord_server_id), do: draft!(conn, discord_server_id)

  defp arrange!("no_poll", conn, discord_server_id),
    do: publish_call_for_interest!(conn, discord_server_id)

  # The payloads of the DatePollClosed the outbox holds.
  defp recorded_closes do
    Server.Repo.all(
      from row in OutboxRow,
        where: row.type == "DatePollClosed",
        order_by: [row.transaction_id, row.sequence],
        select: row.payload
    )
  end

  # A published call for interest with a poll open on it: the event, its
  # organizer, the poll and the IDs of its two date options, Saturday then
  # Sunday.
  defp picking!(conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    event_id = published["event_id"]

    opened = open!(conn, event_id, organizer_id)

    %{
      event_id: event_id,
      organizer_id: organizer_id,
      poll_id: opened["id"],
      options: Enum.map(opened["options"], & &1["id"])
    }
  end

  defp open!(conn, event_id, organizer_id) do
    conn
    |> post_json(
      ~p"/api/events/#{event_id}/date-polls",
      Map.put(@poll, "acting_person_id", organizer_id)
    )
    |> json_response(201)
  end

  defp publish_call_for_interest!(conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id)
    [organizer_id] = drafted["organizer_ids"]

    conn
    |> post_json(
      ~p"/api/events/#{drafted["event_id"]}/publish",
      %{"acting_person_id" => organizer_id}
    )
    |> json_response(200)
  end

  defp draft!(conn, discord_server_id) do
    request = %{
      "acting_person_id" => register_person!(),
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false},
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "call_for_interest",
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

  defp register_person!(discord_user_id \\ unique_snowflake()) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
