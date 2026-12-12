defmodule ServerWeb.PersonalEventViewControllerTest do
  use ServerWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  # Drafting asks for a forum channel in the Discord server, which a
  # Discord server admin set with /setup. Its ID is fresh, so no other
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

  @operation_id "getPersonalEventView"
  @not_found_body %{"errors" => %{"detail" => "Not Found"}}

  # The bot writes the roster with a mention for a Person with a Discord
  # account, their display name otherwise, so each participant comes with
  # both, in the order they joined the event.
  test "GET /api/events/:event_id/personal-view gives the event, the Person's status and the roster, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    first_discord_user_id = unique_snowflake()
    viewer_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    first_to_join = register_person!(first_discord_user_id, "Bea")
    viewer = register_person!(viewer_discord_user_id, "Ada")
    declare_interest!(conn, published["event_id"], first_to_join)
    declare_interest!(conn, published["event_id"], viewer)

    expected_event =
      Map.put(published, "participation_counts", %{
        "interested" => 2,
        "going" => 0,
        "declined" => 0
      })

    expected_body = %{
      "event" => expected_event,
      "participation_status" => "interested",
      "roster" => [
        %{
          "person_id" => first_to_join,
          "display_name" => "Bea",
          "discord_user_id" => first_discord_user_id,
          "status" => "interested"
        },
        %{
          "person_id" => viewer,
          "display_name" => "Ada",
          "discord_user_id" => viewer_discord_user_id,
          "status" => "interested"
        }
      ]
    }

    conn =
      get(
        conn,
        ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # The bot groups the roster by status, Going and Interested, and shows
  # the viewer their own: a Going participant keeps the place they took
  # when they joined.
  test "GET /api/events/:event_id/personal-view gives Going participants on the roster and a Going Person their status, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    first_discord_user_id = unique_snowflake()
    viewer_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    first_to_join = register_person!(first_discord_user_id, "Bea")
    viewer = register_person!(viewer_discord_user_id, "Ada")
    declare_interest!(conn, published["event_id"], first_to_join)
    declare_interest!(conn, published["event_id"], viewer)
    confirm_attendance!(conn, published["event_id"], viewer)

    expected_body = %{
      "participation_status" => "going",
      "roster" => [
        %{
          "person_id" => first_to_join,
          "display_name" => "Bea",
          "discord_user_id" => first_discord_user_id,
          "status" => "interested"
        },
        %{
          "person_id" => viewer,
          "display_name" => "Ada",
          "discord_user_id" => viewer_discord_user_id,
          "status" => "going"
        }
      ]
    }

    conn =
      get(
        conn,
        ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    assert Map.delete(json_response(conn, 200), "event") == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A Declined viewer sees their own status, and is off the roster, which
  # lists only the participants Interested or Going.
  test "GET /api/events/:event_id/personal-view gives a Declined Person their status, off the roster, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    other_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    other = register_person!(other_discord_user_id, "Bea")
    viewer = register_person!(unique_snowflake(), "Ada")
    declare_interest!(conn, published["event_id"], other)
    declare_interest!(conn, published["event_id"], viewer)
    decline_participation!(conn, published["event_id"], viewer)

    expected_body = %{
      "participation_status" => "declined",
      "roster" => [
        %{
          "person_id" => other,
          "display_name" => "Bea",
          "discord_user_id" => other_discord_user_id,
          "status" => "interested"
        }
      ]
    }

    conn =
      get(
        conn,
        ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    assert Map.delete(json_response(conn, 200), "event") == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A Withdrawn viewer sees their own status, and is off the roster, which
  # lists only the participants Interested or Going.
  test "GET /api/events/:event_id/personal-view gives a Withdrawn Person their status, off the roster, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    other_discord_user_id = unique_snowflake()
    published = publish!(conn, discord_server_id)
    other = register_person!(other_discord_user_id, "Bea")
    viewer = register_person!(unique_snowflake(), "Ada")
    declare_interest!(conn, published["event_id"], other)
    declare_interest!(conn, published["event_id"], viewer)
    confirm_attendance!(conn, published["event_id"], viewer)
    withdraw!(conn, published["event_id"], viewer)

    expected_body = %{
      "participation_status" => "withdrawn",
      "roster" => [
        %{
          "person_id" => other,
          "display_name" => "Bea",
          "discord_user_id" => other_discord_user_id,
          "status" => "interested"
        }
      ]
    }

    conn =
      get(
        conn,
        ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    assert Map.delete(json_response(conn, 200), "event") == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # Event Planning keeps a participant's PersonId whatever becomes of the
  # Person: a merge of two Persons (PersonsMerged) will leave one gone
  # while participations still name it. The view is still answered, the
  # gone Person left out of the roster, and logged.
  test "GET /api/events/:event_id/personal-view leaves out of the roster a participant no Person has any more, and logs it",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    gone = register_person!(unique_snowflake(), "Bea")
    viewer = register_person!(unique_snowflake(), "Ada")
    declare_interest!(conn, published["event_id"], gone)
    remove_person!(gone)
    expected_roster = []

    {conn, log} =
      with_log(fn ->
        get(
          conn,
          ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
        )
      end)

    assert json_response(conn, 200)["roster"] == expected_roster
    assert log =~ "[warning]"
    assert log =~ gone
    assert_operation_response(conn, @operation_id)
  end

  # Interested is on the status card, so a Person may open the view first.
  test "GET /api/events/:event_id/personal-view gives a Person with no participation a null status, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    viewer = register_person!(unique_snowflake(), "Ada")
    expected_view = {nil, []}

    conn =
      get(
        conn,
        ~p"/api/events/#{published["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    body = json_response(conn, 200)
    assert {body["participation_status"], body["roster"]} == expected_view
    assert_operation_response(conn, @operation_id)
  end

  # A draft is private to its organizers, and telling it apart from a
  # missing event would reveal it.
  test "GET /api/events/:event_id/personal-view answers the 404 the API spec describes to a Person who does not organize the draft",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted =
      conn
      |> post_json(
        ~p"/api/events",
        draft_request(register_person!(unique_snowflake(), "Cy"), discord_server_id)
      )
      |> json_response(201)

    viewer = register_person!(unique_snowflake(), "Ada")

    conn =
      get(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/personal-view?#{[acting_person_id: viewer]}"
      )

    assert json_response(conn, 404) == @not_found_body
    assert_operation_response(conn, @operation_id)
  end

  # The draft's organizers are the only Persons who may see it, so they
  # get their view of it like that of a published event.
  test "GET /api/events/:event_id/personal-view gives the draft's organizer their view of it, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    organizer = register_person!(unique_snowflake(), "Cy")

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(organizer, discord_server_id))
      |> json_response(201)

    expected_body = %{"event" => drafted, "participation_status" => nil, "roster" => []}

    conn =
      get(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/personal-view?#{[acting_person_id: organizer]}"
      )

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # Unlike getEvent, the view is always some Person's.
  for {label, query} <- [
        {"no Person has", [acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"]},
        {"is not a UUID", [acting_person_id: "80351110224678912"]},
        {"is missing", []}
      ] do
    test "GET /api/events/:event_id/personal-view answers the 422 the API spec describes, naming the acting Person ID, to one that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]

      conn =
        get(conn, ~p"/api/events/#{published["event_id"]}/personal-view?#{unquote(query)}")

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # The clients are built against this contract, so every answer they must
  # handle is in it, beside the 401 and 406 ServerWeb.ApiSpec adds.
  test "the API spec gives getPersonalEventView every answer its clients must handle, each with its schema" do
    expected_responses = [
      {200, "PersonalEventView"},
      {404, "ErrorResponse"},
      {422, "ValidationErrorResponse"}
    ]

    pipeline_statuses = [401, 406, 413]

    operation = ServerWeb.ApiSpec.spec().paths["/api/events/{event_id}/personal-view"].get

    actual_responses =
      for {status, response} <- Enum.sort(operation.responses),
          status not in pipeline_statuses do
        %OpenApiSpex.Reference{"$ref": "#/components/schemas/" <> schema_title} =
          response.content["application/json"].schema

        {status, schema_title}
      end

    assert {operation.operationId, actual_responses} == {@operation_id, expected_responses}
  end

  defp declare_interest!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => person_id})
    |> json_response(200)
  end

  defp decline_participation!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/decline-participation", %{
      "acting_person_id" => person_id
    })
    |> json_response(200)
  end

  defp withdraw!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/withdraw", %{"acting_person_id" => person_id})
    |> json_response(200)
  end

  defp confirm_attendance!(conn, event_id, person_id) do
    conn
    |> post_json(~p"/api/events/#{event_id}/confirm-attendance", %{
      "acting_person_id" => person_id
    })
    |> json_response(200)
  end

  # A draft by a newly registered Person in the Discord server, published
  # in its forum channel, as the API answered it.
  defp publish!(conn, discord_server_id) do
    acting_person_id = register_person!(unique_snowflake(), "Cy")

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    conn
    |> post_json(~p"/api/events/#{drafted["event_id"]}/publish", %{
      "acting_person_id" => acting_person_id
    })
    |> json_response(200)
  end

  # As the clients send it: a JSON body, said to be one.
  defp post_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(request))
  end

  # A draft the spec takes, as the bot sends it for a member of the Discord
  # server it names.
  defp draft_request(acting_person_id, discord_server_id) do
    %{
      "acting_person_id" => acting_person_id,
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false},
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "fixed_date",
      "schedule" => %{
        "starts_at_local" => "2099-06-12T18:00",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180
      },
      "idempotency_key" => "discord-interaction:" <> unique_snowflake()
    }
  end

  # A Person gone from Identity, as a merge into another will leave one,
  # their Discord accounts with them.
  defp remove_person!(person_id) do
    import Ecto.Query

    Server.Repo.delete_all(
      from account in Server.Identity.Infrastructure.DiscordAccountRecord,
        where: account.person_id == ^person_id
    )

    Server.Repo.delete_all(
      from person in Server.Identity.Infrastructure.PersonRecord, where: person.id == ^person_id
    )
  end

  # A Person, as the bot's first interaction for a member registers them,
  # and their PersonId.
  defp register_person!(discord_user_id, display_name) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: display_name
      })

    person.id.value
  end
end
