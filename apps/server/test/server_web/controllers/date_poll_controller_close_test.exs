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
        |> close(event_id, organizer_id)

      body = json_response(closed, 200)

      assert {body["id"], body["status"], body["closed_reason"], body["chosen_option_id"],
              status(conn, event_id), recorded_closes()} ==
               {poll_id, "closed", "organizer", nil, "picking_a_date", expected_recorded}

      assert_operation_response(closed, @operation_id)
    end
  end

  defp close(conn, event_id, acting_person_id),
    do:
      post_json(conn, ~p"/api/events/#{event_id}/date-poll/close", %{
        "acting_person_id" => acting_person_id
      })

  defp status(conn, event_id),
    do: (conn |> get(~p"/api/events/#{event_id}") |> json_response(200))["status"]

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

    opened =
      conn
      |> post_json(
        ~p"/api/events/#{event_id}/date-polls",
        Map.put(@poll, "acting_person_id", organizer_id)
      )
      |> json_response(201)

    %{
      event_id: event_id,
      organizer_id: organizer_id,
      poll_id: opened["id"],
      options: Enum.map(opened["options"], & &1["id"])
    }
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
