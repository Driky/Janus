defmodule ServerWeb.EventControllerTest do
  use ServerWeb.ConnCase, async: true

  import ExUnit.CaptureLog
  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.DomainEvents.{FrozenEvents, Position}
  alias Server.Repo

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  # Drafting asks for a forum channel in the Discord server: a Discord
  # server admin set one with /setup in the one the requests name, as
  # before every draft a member makes. Its ID is fresh, so no other test
  # writes its server settings.
  setup do
    discord_server_id = unique_snowflake()
    set_forum_channel!(discord_server_id)
    {:ok, discord_server_id: discord_server_id}
  end

  @draft_operation_id "draftEvent"
  @get_operation_id "getEvent"
  @publish_operation_id "publishEvent"
  @record_post_operation_id "recordEventForumPost"
  @declare_interest_operation_id "declareInterest"
  @confirm_attendance_operation_id "confirmAttendance"
  @decline_participation_operation_id "declineParticipation"
  @withdraw_participation_operation_id "withdrawParticipation"
  @cancel_operation_id "cancelEvent"
  @set_place_operation_id "setPlace"
  @post_id "1578694137836732500"
  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @acting_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @not_found_body %{"errors" => %{"detail" => "Not Found"}}

  test "POST /api/events drafts the event and answers 201 with it, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    discord_user_id = unique_snowflake()
    acting_person_id = register_person!(discord_user_id)

    expected_body = %{
      "discord_server_id" => discord_server_id,
      "status" => "draft",
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "fixed_date",
      "schedule" => %{
        "starts_at" => "2099-06-12T16:00:00Z",
        "ends_at" => "2099-06-12T19:00:00Z",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180,
        "tentative" => false
      },
      "schedule_event_version" => nil,
      "place" => nil,
      "forum_post" => nil,
      "organizer_ids" => [acting_person_id],
      "organizers" => [
        %{
          "person_id" => acting_person_id,
          "display_name" => "Ada",
          "discord_user_id" => discord_user_id
        }
      ],
      "participation_counts" => %{"interested" => 0, "going" => 0, "declined" => 0},
      "frozen" => false
    }

    conn = post_json(conn, ~p"/api/events", draft_request(acting_person_id, discord_server_id))

    %{"event_id" => event_id} = body = json_response(conn, 201)
    assert Map.delete(body, "event_id") == expected_body
    assert get_resp_header(conn, "location") == ["/api/events/#{event_id}"]
    assert_operation_response(conn, @draft_operation_id)
  end

  # Draft again names the draft it drafts again from, whose place the new
  # draft gets: the form the organizer typed in cannot carry it.
  test "POST /api/events drafts again from a draft with the place it holds and answers 201 with it, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    place = "The boathouse, north shore"
    source = draft!(conn, discord_server_id)
    [organizer_id] = source["organizer_ids"]

    conn
    |> put_json(
      ~p"/api/events/#{source["event_id"]}/place",
      set_place_request(organizer_id, place)
    )
    |> json_response(200)

    request =
      organizer_id
      |> draft_request(discord_server_id)
      |> Map.merge(%{
        "drafted_again_from" => source["event_id"],
        "idempotency_key" => "discord-interaction:" <> unique_snowflake()
      })

    conn = post_json(conn, ~p"/api/events", request)

    assert json_response(conn, 201)["place"] == place
    assert_operation_response(conn, @draft_operation_id)
  end

  # A call for interest: the organizer gauges interest before fixing a
  # date, stating a null schedule.
  test "POST /api/events drafts a call for interest from a null schedule and answers 201 with no schedule, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    request =
      register_person!()
      |> draft_request(discord_server_id)
      |> Map.merge(%{"mode" => "call_for_interest", "schedule" => nil})

    expected = {"draft", nil}

    conn = post_json(conn, ~p"/api/events", request)

    body = json_response(conn, 201)
    assert {body["status"], body["schedule"]} == expected
    assert_operation_response(conn, @draft_operation_id)
  end

  # A bot older than the mode states none: its request is in the mode its
  # schedule states, as the server took it before the mode, so a deploy of
  # the server before the bot drafts what that bot means.
  for {label, schedule_changes, expected_mode} <- [
        {"a schedule", %{}, "fixed_date"},
        {"a null schedule", %{"schedule" => nil}, "call_for_interest"}
      ] do
    test "POST /api/events drafts a body with #{label} and no mode as a #{expected_mode}, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      request =
        register_person!()
        |> draft_request(discord_server_id)
        |> Map.merge(unquote(Macro.escape(schedule_changes)))
        |> Map.delete("mode")

      conn = post_json(conn, ~p"/api/events", request)

      assert json_response(conn, 201)["mode"] == unquote(expected_mode)
      assert_operation_response(conn, @draft_operation_id)
    end
  end

  # A call for interest may carry a tentative date, which the API gives as
  # its schedule.
  test "POST /api/events drafts a call for interest with a tentative date and answers 201 with its mode and that date, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    request =
      register_person!()
      |> draft_request(discord_server_id)
      |> Map.put("mode", "call_for_interest")

    expected = {"draft", "call_for_interest", "2099-06-12T16:00:00Z"}

    conn = post_json(conn, ~p"/api/events", request)

    body = json_response(conn, 201)
    assert {body["status"], body["mode"], body["schedule"]["starts_at"]} == expected
    assert_operation_response(conn, @draft_operation_id)
  end

  # The zone of a draft prefills its organizer's next form.
  test "POST /api/events remembers the draft's time zone as its organizer's", %{
    conn: conn,
    discord_server_id: discord_server_id
  } do
    discord_user_id = unique_snowflake()
    request = draft_request(register_person!(discord_user_id), discord_server_id)
    expected_time_zone = request["schedule"]["time_zone"]

    _conn = post_json(conn, ~p"/api/events", request)

    assert Server.Identity.time_zone_for_discord_user(discord_user_id) ==
             {:ok, expected_time_zone}
  end

  # A tentative date is stated in a zone too, which prefills the form as a
  # fixed date's does.
  test "POST /api/events remembers the zone of a call for interest's tentative date as its organizer's",
       %{conn: conn, discord_server_id: discord_server_id} do
    discord_user_id = unique_snowflake()

    request =
      discord_user_id
      |> register_person!()
      |> draft_request(discord_server_id)
      |> Map.put("mode", "call_for_interest")

    expected_time_zone = request["schedule"]["time_zone"]

    _conn = post_json(conn, ~p"/api/events", request)

    assert Server.Identity.time_zone_for_discord_user(discord_user_id) ==
             {:ok, expected_time_zone}
  end

  # A call for interest with no date has no zone to remember: the
  # organizer's stays the one they had, and nothing went wrong. The log is captured from every
  # process, other tests' included, so only a line naming this organizer
  # counts.
  test "POST /api/events leaves the organizer's remembered time zone as it is when it drafts a call for interest",
       %{conn: conn, discord_server_id: discord_server_id} do
    discord_user_id = unique_snowflake()
    call_for_interest_key = "discord-interaction:1300000000000000021"
    acting_person_id = register_person!(discord_user_id)
    fixed_date = draft_request(acting_person_id, discord_server_id)
    expected_time_zone = fixed_date["schedule"]["time_zone"]

    call_for_interest =
      Map.merge(fixed_date, %{
        "idempotency_key" => call_for_interest_key,
        "mode" => "call_for_interest",
        "schedule" => nil
      })

    _fixed_date = post_json(conn, ~p"/api/events", fixed_date)

    log =
      capture_log(fn ->
        conn |> post_json(~p"/api/events", call_for_interest) |> json_response(201)
      end)

    assert {Server.Identity.time_zone_for_discord_user(discord_user_id), log =~ acting_person_id} ==
             {{:ok, expected_time_zone}, false}
  end

  # A late retry of an older draft must not put back the zone a newer
  # draft remembered: only a request that drafts remembers its zone.
  test "POST /api/events leaves the remembered time zone as it is when it answers a retried draft",
       %{conn: conn, discord_server_id: discord_server_id} do
    discord_user_id = unique_snowflake()
    older = draft_request(register_person!(discord_user_id), discord_server_id)

    newer =
      deep_merge(older, %{
        "idempotency_key" => "discord-interaction:1300000000000000021",
        "schedule" => %{"time_zone" => "America/New_York"}
      })

    expected_time_zone = newer["schedule"]["time_zone"]

    _older = post_json(conn, ~p"/api/events", older)
    _newer = post_json(conn, ~p"/api/events", newer)
    _retried = post_json(conn, ~p"/api/events", older)

    assert Server.Identity.time_zone_for_discord_user(discord_user_id) ==
             {:ok, expected_time_zone}
  end

  # The first request can commit its draft and then die before it
  # remembers the zone (a crash or restart in between): its retry is a
  # replay, which then remembers the zone if the Person remembers none.
  test "POST /api/events remembers the time zone of a retried draft whose organizer remembers none",
       %{conn: conn, discord_server_id: discord_server_id} do
    discord_user_id = unique_snowflake()
    request = draft_request(register_person!(discord_user_id), discord_server_id)
    expected_time_zone = request["schedule"]["time_zone"]

    {:ok, _committed, :drafted} =
      Server.EventPlanning.draft_event(
        %{
          acting_person_id: request["acting_person_id"],
          idempotency_key: request["idempotency_key"],
          discord_server_id: request["server"]["discord_server_id"],
          title: request["title"],
          description: request["description"],
          mode: "fixed_date",
          schedule: %{
            starts_at_local: request["schedule"]["starts_at_local"],
            time_zone: request["schedule"]["time_zone"],
            duration_minutes: request["schedule"]["duration_minutes"]
          }
        },
        Server.EventPlanning.ForumChannelsStubs.WithForum
      )

    _retried = post_json(conn, ~p"/api/events", request)

    assert Server.Identity.time_zone_for_discord_user(discord_user_id) ==
             {:ok, expected_time_zone}
  end

  # The bot retries a draft whose first attempt timed out, with the same
  # key: it gets the event the first attempt drafted, as if it had come
  # through.
  test "POST /api/events answers a retried draft with the same 201, body and Location",
       %{conn: conn, discord_server_id: discord_server_id} do
    request = draft_request(register_person!(), discord_server_id)

    first = post_json(conn, ~p"/api/events", request)
    retried = post_json(conn, ~p"/api/events", request)

    assert {json_response(retried, 201), get_resp_header(retried, "location")} ==
             {json_response(first, 201), get_resp_header(first, "location")}

    assert_operation_response(retried, @draft_operation_id)
  end

  test "POST /api/events answers another draft under a used idempotency key with the 422 the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    request = draft_request(register_person!(), discord_server_id)
    expected_pointers = ["/idempotency_key"]

    _first = post_json(conn, ~p"/api/events", request)
    conn = post_json(conn, ~p"/api/events", %{request | "title" => "Picnic by the river"})

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @draft_operation_id)
  end

  # Paris moves its clocks forward at 02:00 on March 29, 2099.
  describe "POST /api/events with a draft the domain refuses" do
    for {label, changes, pointer} <- [
          {"an acting Person who does not exist",
           %{"acting_person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"}, "/acting_person_id"},
          {"a title that is only whitespace", %{"title" => "   "}, "/title"},
          {"a start in the past", %{"schedule" => %{"starts_at_local" => "2020-06-12T18:00"}},
           "/schedule/starts_at_local"},
          {"a start the zone's clocks skip",
           %{"schedule" => %{"starts_at_local" => "2099-03-29T02:30"}},
           "/schedule/starts_at_local"},
          {"a day the calendar does not have",
           %{"schedule" => %{"starts_at_local" => "2099-02-30T18:00"}},
           "/schedule/starts_at_local"},
          {"a time zone the server does not know",
           %{"schedule" => %{"time_zone" => "Europe/Pariss"}}, "/schedule/time_zone"},
          {"a fixed date with a null schedule", %{"schedule" => nil}, "/schedule"},
          {"a draft to draft again from that no event is",
           %{"drafted_again_from" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a99"},
           "/drafted_again_from"},
          {"a call for interest's tentative start in the past",
           %{
             "mode" => "call_for_interest",
             "schedule" => %{"starts_at_local" => "2020-06-12T18:00"}
           }, "/schedule/starts_at_local"},
          {"a Discord server ID with a final newline",
           %{
             "server" => %{
               "discord_server_id" => "1100000000000000001\n",
               "administrator" => false
             }
           }, "/server/discord_server_id"}
        ] do
      test "answers the 422 the API spec describes, naming the field: #{label}", %{
        conn: conn,
        discord_server_id: discord_server_id
      } do
        changes = unquote(Macro.escape(changes))
        expected_pointers = [unquote(pointer)]
        request = deep_merge(draft_request(register_person!(), discord_server_id), changes)

        conn = post_json(conn, ~p"/api/events", request)

        %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
        assert_operation_response(conn, @draft_operation_id)
      end
    end
  end

  # Only the bot reads Discord interactions, so only its token may state
  # where a member acts and their admin rights there.
  test "POST /api/events answers 403 to a client other than the bot stating a Discord server",
       %{conn: conn, discord_server_id: discord_server_id} do
    expected_status = 403
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn =
      conn
      |> put_api_token(:web)
      |> post_json(~p"/api/events", draft_request(@acting_person_id, discord_server_id))

    assert json_response(conn, expected_status) == expected_body
    assert_operation_response(conn, @draft_operation_id)
  end

  # No Discord server admin ran /setup in the Discord server yet, so an
  # event drafted there could never be published: the bot tells the member
  # so.
  test "POST /api/events answers the 409 the API spec describes, saying the Discord server has no forum channel, drafting nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    without_forum_channel = "1100000000000000002"

    request =
      deep_merge(draft_request(register_person!(), discord_server_id), %{
        "server" => %{"discord_server_id" => without_forum_channel}
      })

    expected_body = %{
      "errors" => %{
        "detail" =>
          "The Discord server has no forum channel yet: a Discord server admin must run /setup there first.",
        "reason" => "no_forum_channel"
      }
    }

    conn = post_json(conn, ~p"/api/events", request)

    assert json_response(conn, 409) == expected_body
    assert_operation_response(conn, @draft_operation_id)
    assert Server.Repo.aggregate(Server.EventPlanning.Infrastructure.EventRecord, :count) == 0
  end

  # An event belongs to the Discord server whose forum it is posted in,
  # and only the bot may state one, so the web app cannot draft at all.
  test "POST /api/events answers a draft from the web app, which states no Discord server, with the 422 the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    request = Map.delete(draft_request(@acting_person_id, discord_server_id), "server")
    expected_status = 422
    expected_pointers = ["/server"]

    conn = conn |> put_api_token(:web) |> post_json(~p"/api/events", request)

    %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @draft_operation_id)
  end

  # The bounds count graphemes, the characters people see: a decomposed
  # "e" with its accent is one grapheme of two code points.
  describe "POST /api/events with a draft at the edge of the API spec's bounds" do
    for {label, changes} <- [
          {"an empty description", %{"description" => ""}},
          {"a title of 100 characters", %{"title" => String.duplicate("a", 100)}},
          {"a title of 100 graphemes of two code points each",
           %{"title" => String.duplicate("e\u0301", 100)}},
          {"a description of 4000 characters", %{"description" => String.duplicate("a", 4000)}}
        ] do
      test "answers the 201 the API spec describes: #{label}", %{
        conn: conn,
        discord_server_id: discord_server_id
      } do
        request =
          Map.merge(
            draft_request(register_person!(), discord_server_id),
            unquote(Macro.escape(changes))
          )

        expected_status = 201

        conn = post_json(conn, ~p"/api/events", request)

        assert json_response(conn, expected_status)
        assert_operation_response(conn, @draft_operation_id)
      end
    end
  end

  describe "POST /api/events with a draft the API spec refuses" do
    for {label, changes, removed, pointer} <- [
          {"an acting Person ID that is not a UUID", %{"acting_person_id" => "80351110224678912"},
           [], "/acting_person_id"},
          {"no acting Person ID", %{}, ["acting_person_id"], "/acting_person_id"},
          {"no Discord server", %{}, ["server"], "/server"},
          {"an empty title", %{"title" => ""}, [], "/title"},
          {"a title over 100 characters", %{"title" => String.duplicate("a", 101)}, [], "/title"},
          {"a description over 4000 characters", %{"description" => String.duplicate("a", 4001)},
           [], "/description"},
          {"a start with seconds",
           %{
             "schedule" => %{
               "starts_at_local" => "2099-06-12T18:00:00",
               "time_zone" => "Europe/Paris",
               "duration_minutes" => 180
             }
           }, [], "/schedule/starts_at_local"},
          {"a start with an offset",
           %{
             "schedule" => %{
               "starts_at_local" => "2099-06-12T18:00+02:00",
               "time_zone" => "Europe/Paris",
               "duration_minutes" => 180
             }
           }, [], "/schedule/starts_at_local"},
          {"a duration over 30 days",
           %{
             "schedule" => %{
               "starts_at_local" => "2099-06-12T18:00",
               "time_zone" => "Europe/Paris",
               "duration_minutes" => 43_201
             }
           }, [], "/schedule/duration_minutes"},
          {"a string in place of a schedule", %{"schedule" => "2099-06-12T18:00"}, [],
           "/schedule"},
          {"no schedule", %{}, ["schedule"], "/schedule"},
          {"a date in place of a schedule", %{"date" => "2099-06-12"}, ["schedule"], "/date"},
          {"an empty idempotency key", %{"idempotency_key" => ""}, [], "/idempotency_key"},
          {"no idempotency key", %{}, ["idempotency_key"], "/idempotency_key"},
          {"a mode the spec does not list, such as a poll", %{"mode" => "poll"}, [], "/mode"},
          {"a field the spec does not describe", %{"kind" => "poll"}, [], "/kind"}
        ] do
      test "answers the 422 the API spec describes, naming the field: #{label}", %{
        conn: conn,
        discord_server_id: discord_server_id
      } do
        request =
          draft_request(@acting_person_id, discord_server_id)
          |> Map.merge(unquote(Macro.escape(changes)))
          |> Map.drop(unquote(removed))

        expected_status = 422
        expected_pointers = [unquote(pointer)]

        conn = post_json(conn, ~p"/api/events", request)

        %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
        assert_operation_response(conn, @draft_operation_id)
      end
    end
  end

  # Plug.Parsers refuses a body that is not JSON before the controller runs,
  # and Phoenix renders its 400 with ErrorJSON.
  test "POST /api/events answers a malformed JSON body with the 400 the API spec describes",
       %{conn: conn} do
    malformed_json = ~s({"title": )
    expected_status = 400

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/events", malformed_json)
      end)

    assert_error_body_described(body, :post, "/api/events", expected_status)
  end

  # A client that drafts an event learns where to read it back.
  test "the API spec gives a drafted event's 201 a Location header, the event's URL" do
    header_name = "Location"
    created_status = 201
    expected_schema = %OpenApiSpex.Schema{type: :string}

    response = ServerWeb.ApiSpec.spec().paths["/api/events"].post.responses[created_status]
    header = (response.headers || %{})[header_name]

    assert header.schema == expected_schema
    assert header.description =~ "/api/events/{event_id}"
  end

  # Both clients read events: the bot for the Person its interaction
  # resolved, the web app for its signed-in Person.
  test "GET /api/events/:event_id gives an organizer their draft, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    acting_person_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    conn =
      conn
      |> put_api_token(:web)
      |> get(~p"/api/events/#{drafted["event_id"]}?#{[acting_person_id: acting_person_id]}")

    assert json_response(conn, 200) == drafted
    assert_operation_response(conn, @get_operation_id)
  end

  # The bot writes the organizers on the status card: a mention for a
  # Person with a Discord account, their display name otherwise.
  test "GET /api/events/:event_id names the event's organizers with their display names and Discord accounts",
       %{conn: conn, discord_server_id: discord_server_id} do
    discord_user_id = unique_snowflake()
    acting_person_id = register_person!(discord_user_id)

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    expected_organizers = [
      %{
        "person_id" => acting_person_id,
        "display_name" => "Ada",
        "discord_user_id" => discord_user_id
      }
    ]

    conn =
      get(conn, ~p"/api/events/#{drafted["event_id"]}?#{[acting_person_id: acting_person_id]}")

    assert json_response(conn, 200)["organizers"] == expected_organizers
    assert_operation_response(conn, @get_operation_id)
  end

  # Event Planning keeps an organizer's PersonId whatever becomes of the
  # Person: a merge of two Persons (PersonsMerged) will leave one gone
  # while events still name it. The event is still answered, the gone
  # Person left out of organizers, kept in organizer_ids, and logged.
  test "GET /api/events/:event_id leaves out of organizers an organizer no Person has any more, and logs it",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    remove_person!(organizer_id)

    {conn, log} = with_log(fn -> get(conn, ~p"/api/events/#{published["event_id"]}") end)

    body = json_response(conn, 200)

    assert {body["organizer_ids"], body["organizers"]} == {[organizer_id], []}
    assert log =~ "[warning]"
    assert log =~ organizer_id
    assert_operation_response(conn, @get_operation_id)
  end

  # The status card and the setup card say so while the bot holds back
  # the event's domain events behind a failed critical handler. Frozen for
  # a consumer of its own, so no other test's checkpoint is touched.
  @tag :capture_log
  test "GET /api/events/:event_id says the event is frozen while a consumer holds back its domain events, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    consumer = "consumer_#{System.unique_integer([:positive])}"
    published = publish!(conn, discord_server_id)
    event_id = published["event_id"]
    error = "The domain event handler Bot.Notify failed: it returned :error"

    # The stream message its EventPublished is: the last recorded about it.
    %{rows: [[transaction_id, sequence]]} =
      Repo.query!(
        "SELECT transaction_id, sequence FROM domain_events.outbox " <>
          "WHERE payload->>'event_id' = $1 ORDER BY transaction_id DESC, sequence DESC LIMIT 1",
        [event_id]
      )

    position = %Position{transaction_id: transaction_id, sequence: sequence}
    {:ok, _frozen} = FrozenEvents.freeze(consumer, position, event_id, error)

    conn = get(conn, ~p"/api/events/#{event_id}")

    assert json_response(conn, 200)["frozen"] == true
    assert_operation_response(conn, @get_operation_id)
  end

  # The status card shows the count, redrawn from this read.
  test "GET /api/events/:event_id counts the participants Interested in the event, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    first_discord_user_id = unique_snowflake()
    second_discord_user_id = unique_snowflake()
    expected_counts = %{"interested" => 2, "going" => 0, "declined" => 0}
    published = publish!(conn, discord_server_id)
    declare_interest_path = ~p"/api/events/#{published["event_id"]}/declare-interest"

    conn
    |> post_json(
      declare_interest_path,
      declare_interest_request(register_person!(first_discord_user_id))
    )
    |> json_response(200)

    conn
    |> post_json(
      declare_interest_path,
      declare_interest_request(register_person!(second_discord_user_id))
    )
    |> json_response(200)

    conn = get(conn, ~p"/api/events/#{published["event_id"]}")

    assert json_response(conn, 200)["participation_counts"] == expected_counts
    assert_operation_response(conn, @get_operation_id)
  end

  # The status card shows the Going count, the headcount while plus-ones do
  # not exist, redrawn from this read.
  test "GET /api/events/:event_id counts the participants Going apart from those Interested, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    expected_counts = %{"interested" => 1, "going" => 1, "declined" => 0}
    published = publish!(conn, discord_server_id)
    interested = register_person!()
    going = register_person!()
    declare_interest!(conn, published["event_id"], interested)
    declare_interest!(conn, published["event_id"], going)

    conn
    |> post_json(
      ~p"/api/events/#{published["event_id"]}/confirm-attendance",
      confirm_attendance_request(going)
    )
    |> json_response(200)

    conn = get(conn, ~p"/api/events/#{published["event_id"]}")

    assert json_response(conn, 200)["participation_counts"] == expected_counts
    assert_operation_response(conn, @get_operation_id)
  end

  # The status card shows the Declined count, redrawn from this read: a
  # Person who never was on the roster counts as one who left it.
  test "GET /api/events/:event_id counts the participants Declined apart from those Interested and Going, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    expected_counts = %{"interested" => 0, "going" => 0, "declined" => 2}
    published = publish!(conn, discord_server_id)
    left_the_roster = register_person!()
    never_on_the_roster = register_person!()
    declare_interest!(conn, published["event_id"], left_the_roster)

    decline_participation!(conn, published["event_id"], left_the_roster)
    decline_participation!(conn, published["event_id"], never_on_the_roster)

    conn = get(conn, ~p"/api/events/#{published["event_id"]}")

    assert json_response(conn, 200)["participation_counts"] == expected_counts
    assert_operation_response(conn, @get_operation_id)
  end

  # The date people confirm Going for is the one a fixed date's publishing
  # fixed, its EventPublished the event's second domain event: the bot
  # asks to confirm only for the domain event that set it, and its
  # buttons carry it.
  test "GET /api/events/:event_id gives the Event version of the domain event that set the date people confirm for, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    expected_schedule_event_version = 2
    published = publish!(conn, discord_server_id)

    conn = get(conn, ~p"/api/events/#{published["event_id"]}")

    assert json_response(conn, 200)["schedule_event_version"] == expected_schedule_event_version
    assert_operation_response(conn, @get_operation_id)
  end

  test "GET /api/events/:event_id gives the mode the event was drafted in, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    expected_mode = "fixed_date"
    published = publish!(conn, discord_server_id)

    conn = get(conn, ~p"/api/events/#{published["event_id"]}")

    assert json_response(conn, 200)["mode"] == expected_mode
    assert_operation_response(conn, @get_operation_id)
  end

  test "GET /api/events/:event_id gives the event's place, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    place = "The boathouse, north shore"
    published = publish!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]

    conn
    |> put_json(
      ~p"/api/events/#{published["event_id"]}/place",
      set_place_request(organizer_id, place)
    )
    |> json_response(200)

    conn = get(conn, ~p"/api/events/#{published["event_id"]}")

    assert json_response(conn, 200)["place"] == place
    assert_operation_response(conn, @get_operation_id)
  end

  # A draft has no forum post yet: its forum channel is fixed when it is
  # published.
  test "GET /api/events/:event_id gives a draft no forum post", %{
    conn: conn,
    discord_server_id: discord_server_id
  } do
    acting_person_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    conn =
      get(conn, ~p"/api/events/#{drafted["event_id"]}?#{[acting_person_id: acting_person_id]}")

    assert Map.fetch(json_response(conn, 200), "forum_post") == {:ok, nil}
    assert_operation_response(conn, @get_operation_id)
  end

  # A draft is private to its organizers, and telling it apart from a
  # missing event would reveal it.
  test "GET /api/events/:event_id answers the 404 the API spec describes to a Person who does not organize the draft",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    reader = register_person!()

    conn = get(conn, ~p"/api/events/#{drafted["event_id"]}?#{[acting_person_id: reader]}")

    assert json_response(conn, 404) == @not_found_body
    assert_operation_response(conn, @get_operation_id)
  end

  # The bot's domain event handlers act for no Person, and see published
  # events only.
  test "GET /api/events/:event_id answers the 404 the API spec describes to a reader acting for no Person reading a draft",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)

    conn = get(conn, ~p"/api/events/#{drafted["event_id"]}")

    assert json_response(conn, 404) == @not_found_body
    assert_operation_response(conn, @get_operation_id)
  end

  test "GET /api/events/:event_id answers the 404 the API spec describes under an ID no event has",
       %{conn: conn} do
    conn = get(conn, ~p"/api/events/#{@event_id}")

    assert json_response(conn, 404) == @not_found_body
    assert_operation_response(conn, @get_operation_id)
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "GET /api/events/:event_id answers the 422 the API spec describes to an acting Person ID that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      drafted = draft!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]

      conn =
        get(
          conn,
          ~p"/api/events/#{drafted["event_id"]}?#{[acting_person_id: unquote(acting_person_id)]}"
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @get_operation_id)
    end
  end

  describe "GET /api/events/:event_id with parameters the API spec refuses" do
    for {label, event_id, query, pointer} <- [
          {"an event ID that is not a UUID", "picnic",
           [acting_person_id: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"], "/event_id"},
          {"an acting Person ID that is not a UUID", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
           [acting_person_id: "80351110224678912"], "/acting_person_id"}
        ] do
      test "answers the 422 the API spec describes, naming the parameter: #{label}", %{
        conn: conn
      } do
        event_id = unquote(event_id)
        query = unquote(query)
        expected_status = 422
        expected_pointers = [unquote(pointer)]

        conn = get(conn, ~p"/api/events/#{event_id}?#{query}")

        %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
        assert_operation_response(conn, @get_operation_id)
      end
    end
  end

  # Both clients may publish, neither stating a Discord server: the web app
  # for the Person of its session, the bot for the Person its interaction
  # resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/publish publishes an organizer's draft for #{label}, in its Discord server's forum channel, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      acting_person_id = register_person!()

      drafted =
        conn
        |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
        |> json_response(201)

      forum_channel_id = set_forum_channel!(discord_server_id)
      request = publish_request(acting_person_id, nil)
      expected_forum_post = %{"forum_channel_id" => forum_channel_id, "post_id" => nil}

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{drafted["event_id"]}/publish", request)

      body = json_response(conn, 200)
      assert {body["status"], body["forum_post"]} == {"scheduled", expected_forum_post}
      assert_operation_response(conn, @publish_operation_id)
    end
  end

  # A call for interest has no date yet: published, it gauges interest.
  test "POST /api/events/:event_id/publish publishes a call for interest as gauging interest, with no schedule, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    acting_person_id = register_person!()

    drafted =
      conn
      |> post_json(
        ~p"/api/events",
        acting_person_id
        |> draft_request(discord_server_id)
        |> Map.merge(%{"mode" => "call_for_interest", "schedule" => nil})
      )
      |> json_response(201)

    expected = {"gauging_interest", nil}

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/publish",
        publish_request(acting_person_id, nil)
      )

    body = json_response(conn, 200)
    assert {body["status"], body["schedule"]} == expected
    assert_operation_response(conn, @publish_operation_id)
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it. Being Discord server admin of the event's
  # Discord server makes nobody an organizer, and the request states no
  # role, so such a Person is any Person who does not organize the draft.
  test "POST /api/events/:event_id/publish answers the 404 the API spec describes to a Person who does not organize the draft, publishing nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    organizer_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(organizer_id, discord_server_id))
      |> json_response(201)

    other_person_id = register_person!()
    expected_status = :draft
    expected_published_count = 0

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/publish",
        publish_request(other_person_id, nil)
      )

    {:ok, read} =
      Server.EventPlanning.get_event(%{
        event_id: drafted["event_id"],
        acting_person_id: organizer_id
      })

    assert {json_response(conn, 404), read.status, published_count()} ==
             {@not_found_body, expected_status, expected_published_count}

    assert_operation_response(conn, @publish_operation_id)
  end

  test "POST /api/events/:event_id/publish answers the 404 the API spec describes under an ID no event has",
       %{conn: conn} do
    acting_person_id = register_person!()

    conn =
      post_json(
        conn,
        ~p"/api/events/#{@event_id}/publish",
        publish_request(acting_person_id, nil)
      )

    assert json_response(conn, 404) == @not_found_body
    assert_operation_response(conn, @publish_operation_id)
  end

  # A second click, or two clicks racing: the bot reads the event again
  # and shows it as it is.
  test "POST /api/events/:event_id/publish answers the 409 the API spec describes, saying it is not a draft, to an event already published",
       %{conn: conn, discord_server_id: discord_server_id} do
    acting_person_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    path = ~p"/api/events/#{drafted["event_id"]}/publish"
    request = publish_request(acting_person_id, nil)
    _published = conn |> post_json(path, request) |> json_response(200)

    expected_body = %{
      "errors" => %{
        "detail" => "The event is not a draft: it is already published, or cancelled.",
        "reason" => "not_a_draft"
      }
    }

    conn = post_json(conn, path, request)

    assert json_response(conn, 409) == expected_body
    assert_operation_response(conn, @publish_operation_id)
  end

  # The event's Discord server has no forum channel. Drafting refuses such
  # a Discord server, so the draft is made through Event Planning with a
  # port that reports one, to reach publishing's own check: a draft made
  # before drafting checked. The bot tells the member so, and the event
  # stays a draft.
  test "POST /api/events/:event_id/publish answers the 409 the API spec describes, saying the Discord server has no forum channel, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    acting_person_id = register_person!()
    request = draft_request(acting_person_id, discord_server_id)
    without_forum_channel = "1100000000000000002"

    {:ok, drafted, :drafted} =
      Server.EventPlanning.draft_event(
        %{
          acting_person_id: acting_person_id,
          idempotency_key: request["idempotency_key"],
          discord_server_id: without_forum_channel,
          title: request["title"],
          description: request["description"],
          mode: "fixed_date",
          schedule: %{
            starts_at_local: request["schedule"]["starts_at_local"],
            time_zone: request["schedule"]["time_zone"],
            duration_minutes: request["schedule"]["duration_minutes"]
          }
        },
        Server.EventPlanning.ForumChannelsStubs.WithForum
      )

    expected_body = %{
      "errors" => %{
        "detail" =>
          "The event's Discord server has no forum channel yet: a Discord server admin must run /setup there first.",
        "reason" => "no_forum_channel"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted.id.value}/publish",
        publish_request(acting_person_id, nil)
      )

    assert json_response(conn, 409) == expected_body
    assert_operation_response(conn, @publish_operation_id)
  end

  # Drafted for a start that has passed since: the bot tells the member
  # so, and the event stays a draft.
  test "POST /api/events/:event_id/publish answers the 409 the API spec describes, saying the start has passed, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    acting_person_id = register_person!()
    request = draft_request(acting_person_id, discord_server_id)
    drafted_at = ~U[2020-01-01 00:00:00Z]
    past_start_local = "2020-06-12T18:00"

    {:ok, drafted, :drafted} =
      Server.EventPlanning.draft_event(
        %{
          acting_person_id: acting_person_id,
          idempotency_key: request["idempotency_key"],
          discord_server_id: request["server"]["discord_server_id"],
          title: request["title"],
          description: request["description"],
          mode: "fixed_date",
          schedule: %{
            starts_at_local: past_start_local,
            time_zone: request["schedule"]["time_zone"],
            duration_minutes: request["schedule"]["duration_minutes"]
          }
        },
        Server.EventPlanning.ForumChannelsStubs.WithForum,
        drafted_at
      )

    expected_outbox_count = 1

    expected_body = %{
      "errors" => %{
        "detail" => "The event's start has passed: it can no longer be published.",
        "reason" => "start_passed"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted.id.value}/publish",
        publish_request(acting_person_id, nil)
      )

    read =
      Server.EventPlanning.get_event(%{
        event_id: drafted.id.value,
        acting_person_id: acting_person_id
      })

    assert {json_response(conn, 409), read,
            Server.Repo.aggregate(Server.DomainEvents.OutboxRow, :count)} ==
             {expected_body, {:ok, drafted}, expected_outbox_count}

    assert_operation_response(conn, @publish_operation_id)
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "POST /api/events/:event_id/publish answers the 422 the API spec describes to an acting Person ID that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      drafted = draft!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]

      conn =
        post_json(
          conn,
          ~p"/api/events/#{drafted["event_id"]}/publish",
          publish_request(unquote(acting_person_id), nil)
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @publish_operation_id)
    end
  end

  # Only the event's organizers publish it, whatever their role in its
  # Discord server, so publishing takes no Discord server context: it is a
  # field the spec does not describe, from the bot as from any client, even
  # for an organizer who is Discord server admin there.
  for client <- [:bot, :web] do
    test "POST /api/events/:event_id/publish answers the 422 the API spec describes, naming /server, to a Discord server the #{client} client states, publishing nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      organizer_id = register_person!()

      drafted =
        conn
        |> post_json(~p"/api/events", draft_request(organizer_id, discord_server_id))
        |> json_response(201)

      server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      expected_pointers = ["/server"]
      expected_published_count = 0

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(
          ~p"/api/events/#{drafted["event_id"]}/publish",
          publish_request(organizer_id, server)
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), published_count()} ==
               {expected_pointers, expected_published_count}

      assert_operation_response(conn, @publish_operation_id)
    end
  end

  describe "POST /api/events/:event_id/publish with a request the API spec refuses" do
    for {label, event_id, request, pointer} <- [
          {"an event ID that is not a UUID", "picnic",
           %{"acting_person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"}, "/event_id"},
          {"an acting Person ID that is not a UUID", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
           %{"acting_person_id" => "80351110224678912"}, "/acting_person_id"},
          {"no acting Person ID", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c", %{},
           "/acting_person_id"},
          {"a field the spec does not describe", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
           %{"acting_person_id" => "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b", "notify" => true},
           "/notify"}
        ] do
      test "answers the 422 the API spec describes, naming the field: #{label}", %{conn: conn} do
        event_id = unquote(event_id)
        request = unquote(Macro.escape(request))
        expected_status = 422
        expected_pointers = [unquote(pointer)]

        conn = post_json(conn, ~p"/api/events/#{event_id}/publish", request)

        %{"errors" => %{"fields" => fields}} = json_response(conn, expected_status)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
        assert_operation_response(conn, @publish_operation_id)
      end
    end
  end

  # The bot records the post it created for a published event.
  test "PUT /api/events/:event_id/forum-post records the post of a published event and answers it, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)

    conn =
      put_json(conn, ~p"/api/events/#{published["event_id"]}/forum-post", %{"post_id" => @post_id})

    assert json_response(conn, 200)["forum_post"] == %{
             "forum_channel_id" => published["forum_post"]["forum_channel_id"],
             "post_id" => @post_id
           }

    assert_operation_response(conn, @record_post_operation_id)
  end

  # Only the bot creates forum posts.
  test "PUT /api/events/:event_id/forum-post answers 403 to a client other than the bot, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn =
      conn
      |> put_api_token(:web)
      |> put_json(~p"/api/events/#{published["event_id"]}/forum-post", %{"post_id" => @post_id})

    assert json_response(conn, 403) == expected_body
    assert_operation_response(conn, @record_post_operation_id)
  end

  # First writer wins: the bot whose post lost reads the event to learn
  # which post won, and deletes its own.
  test "PUT /api/events/:event_id/forum-post answers the 409 the API spec describes to another post once one is recorded, keeping the first",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    path = ~p"/api/events/#{published["event_id"]}/forum-post"
    recorded = conn |> put_json(path, %{"post_id" => @post_id}) |> json_response(200)
    expected_body = %{"errors" => %{"detail" => "Conflict"}}

    conn = put_json(conn, path, %{"post_id" => "1578694137836732501"})

    assert json_response(conn, 409) == expected_body
    assert_operation_response(conn, @record_post_operation_id)

    assert conn
           |> recycle()
           |> put_api_token(:bot)
           |> get(~p"/api/events/#{published["event_id"]}")
           |> json_response(200) ==
             recorded
  end

  # A draft has no forum channel yet, so no post.
  test "PUT /api/events/:event_id/forum-post answers the 409 the API spec describes to a draft",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    expected_body = %{"errors" => %{"detail" => "Conflict"}}

    conn =
      put_json(conn, ~p"/api/events/#{drafted["event_id"]}/forum-post", %{"post_id" => @post_id})

    assert json_response(conn, 409) == expected_body
    assert_operation_response(conn, @record_post_operation_id)
  end

  test "PUT /api/events/:event_id/forum-post answers the 404 the API spec describes under an ID no event has",
       %{conn: conn} do
    conn = put_json(conn, ~p"/api/events/#{@event_id}/forum-post", %{"post_id" => @post_id})

    assert json_response(conn, 404) == @not_found_body
    assert_operation_response(conn, @record_post_operation_id)
  end

  describe "PUT /api/events/:event_id/forum-post with a request the API spec refuses" do
    for {label, event_id, request, pointer} <- [
          {"an event ID that is not a UUID", "picnic", %{"post_id" => "1578694137836732500"},
           "/event_id"},
          {"a post ID that is no snowflake", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
           %{"post_id" => "01578694137836732500"}, "/post_id"},
          {"no post ID", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c", %{}, "/post_id"},
          {"a field the spec does not describe", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c",
           %{"post_id" => "1578694137836732500", "message_id" => "1"}, "/message_id"}
        ] do
      test "answers the 422 the API spec describes, naming the field: #{label}", %{conn: conn} do
        expected_pointers = [unquote(pointer)]

        conn =
          put_json(
            conn,
            ~p"/api/events/#{unquote(event_id)}/forum-post",
            unquote(Macro.escape(request))
          )

        %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
        assert Enum.map(fields, & &1["pointer"]) == expected_pointers
        assert_operation_response(conn, @record_post_operation_id)
      end
    end
  end

  # The spec's pattern lets an ID with a final newline through; the domain
  # refuses it.
  test "PUT /api/events/:event_id/forum-post answers the 422 the API spec describes to a post ID the domain refuses",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    expected_pointers = ["/post_id"]

    conn =
      put_json(conn, ~p"/api/events/#{published["event_id"]}/forum-post", %{
        "post_id" => @post_id <> "\n"
      })

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert Enum.map(fields, & &1["pointer"]) == expected_pointers
    assert_operation_response(conn, @record_post_operation_id)
  end

  # The bot retries a record whose answer it did not get.
  test "PUT /api/events/:event_id/forum-post answers a retry of the post recorded with the event as it is",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    path = ~p"/api/events/#{published["event_id"]}/forum-post"
    recorded = conn |> put_json(path, %{"post_id" => @post_id}) |> json_response(200)

    conn = put_json(conn, path, %{"post_id" => @post_id})

    assert json_response(conn, 200) == recorded
    assert_operation_response(conn, @record_post_operation_id)
  end

  test "PUT /api/events/:event_id/forum-post answers a malformed JSON body with the 400 the API spec describes",
       %{conn: conn} do
    malformed_json = ~s({"post_id": )
    expected_status = 400

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> put(~p"/api/events/#{@event_id}/forum-post", malformed_json)
      end)

    assert_error_body_described(body, :put, "/api/events/{event_id}/forum-post", expected_status)
  end

  # Both clients may declare interest: the web app for the Person of its
  # session, the bot for the Person its interaction resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/declare-interest declares the interest of a Person for #{label}, answering their participation, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()

      expected_body = %{
        "event_id" => published["event_id"],
        "person_id" => person_id,
        "status" => "interested"
      }

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(
          ~p"/api/events/#{published["event_id"]}/declare-interest",
          declare_interest_request(person_id)
        )

      assert json_response(conn, 200) == expected_body
      assert_operation_response(conn, @declare_interest_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "POST /api/events/:event_id/declare-interest answers the 404 the API spec describes to a Person who may not see the draft, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    person_id = register_person!()
    expected_declared_count = 0

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/declare-interest",
        declare_interest_request(person_id)
      )

    assert {json_response(conn, 404), declared_count()} ==
             {@not_found_body, expected_declared_count}

    assert_operation_response(conn, @declare_interest_operation_id)
  end

  # Only the API lets an organizer ask: a draft has no post to click on.
  test "POST /api/events/:event_id/declare-interest answers the 409 the API spec describes, saying the event is not published, to a draft's organizer, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    organizer_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(organizer_id, discord_server_id))
      |> json_response(201)

    expected_declared_count = 0

    expected_body = %{
      "errors" => %{
        "detail" => "The event is not published: it takes no interest while it is a draft.",
        "reason" => "not_published"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/declare-interest",
        declare_interest_request(organizer_id)
      )

    assert {json_response(conn, 409), declared_count()} ==
             {expected_body, expected_declared_count}

    assert_operation_response(conn, @declare_interest_operation_id)
  end

  # No story moves an event past Scheduled yet, so the stored event is put
  # there directly, as the story that makes an event take place will.
  test "POST /api/events/:event_id/declare-interest answers the 409 the API spec describes, saying the event no longer takes interest, to an event that took place, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    took_place!(published["event_id"])
    person_id = register_person!()
    expected_declared_count = 0

    expected_body = %{
      "errors" => %{
        "detail" =>
          "The event no longer takes interest: it took place, is settling up, done or cancelled.",
        "reason" => "no_longer_open"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/declare-interest",
        declare_interest_request(person_id)
      )

    assert {json_response(conn, 409), declared_count()} ==
             {expected_body, expected_declared_count}

    assert_operation_response(conn, @declare_interest_operation_id)
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "POST /api/events/:event_id/declare-interest answers the 422 the API spec describes to an acting Person ID that #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]
      expected_declared_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/declare-interest",
          declare_interest_request(unquote(acting_person_id))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), declared_count()} ==
               {expected_pointers, expected_declared_count}

      assert_operation_response(conn, @declare_interest_operation_id)
    end
  end

  # Anyone who may see the event may declare interest, whatever their role
  # in its Discord server, so the request takes no Discord server context:
  # it is a field the spec does not describe, from the bot as from any
  # client.
  for client <- [:bot, :web] do
    test "POST /api/events/:event_id/declare-interest answers the 422 the API spec describes, naming /server, to a Discord server the #{client} client states, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()
      server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      request = Map.put(declare_interest_request(person_id), "server", server)
      expected_pointers = ["/server"]
      expected_declared_count = 0

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{published["event_id"]}/declare-interest", request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), declared_count()} ==
               {expected_pointers, expected_declared_count}

      assert_operation_response(conn, @declare_interest_operation_id)
    end
  end

  # Both clients may confirm attendance: the web app for the Person of its
  # session, the bot for the Person its interaction resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/confirm-attendance makes an Interested participant Going for #{label}, answering their participation, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()
      declare_interest!(conn, published["event_id"], person_id)

      expected_body = %{
        "event_id" => published["event_id"],
        "person_id" => person_id,
        "status" => "going"
      }

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(
          ~p"/api/events/#{published["event_id"]}/confirm-attendance",
          confirm_attendance_request(person_id)
        )

      assert json_response(conn, 200) == expected_body
      assert_operation_response(conn, @confirm_attendance_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "POST /api/events/:event_id/confirm-attendance answers the 404 the API spec describes to a Person who may not see the draft, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    person_id = register_person!()
    expected_confirmed_count = 0

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/confirm-attendance",
        confirm_attendance_request(person_id)
      )

    assert {json_response(conn, 404), confirmed_count()} ==
             {@not_found_body, expected_confirmed_count}

    assert_operation_response(conn, @confirm_attendance_operation_id)
  end

  # Each refusal is a reason of its own, so the bot tells the member why.
  # Only the API lets an organizer ask about their draft, which has no post
  # to click on; no story moves an event past Scheduled through the API, so
  # the stored event is put there directly.
  for {label, arrangement, reason, detail} <- [
        {"a draft's organizer", :own_draft, "not_published",
         "The event is not published: it takes no Going while it is a draft."},
        {"a participant of an event that took place", :took_place, "no_longer_open",
         "The event no longer takes Going: it took place, is settling up, done or cancelled."},
        {"a participant of an event gauging interest", :gauging_interest, "not_scheduled",
         "The event is not scheduled yet: it takes Going once its date is fixed."},
        {"a Person who never declared interest", :not_on_roster, "not_on_roster",
         "The Person is not on the event's roster: they must declare interest first."}
      ] do
    test "POST /api/events/:event_id/confirm-attendance answers the 409 the API spec describes to #{label}, saying #{reason}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, person_id} = arrange_going(unquote(arrangement), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}
      expected_confirmed_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{event_id}/confirm-attendance",
          confirm_attendance_request(person_id)
        )

      assert {json_response(conn, 409), confirmed_count()} ==
               {expected_body, expected_confirmed_count}

      assert_operation_response(conn, @confirm_attendance_operation_id)
    end
  end

  # The status card or a confirm request drew Going for the date the
  # publishing fixed, the event's second domain event; the organizer moved
  # the date since.
  test "POST /api/events/:event_id/confirm-attendance answers the 409 the API spec describes to a Going drawn for a date the event no longer has, saying date_changed, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    person_id = register_person!()
    declare_interest!(conn, published["event_id"], person_id)
    reschedule!(conn, published)
    published_version = 2

    expected_body = %{
      "errors" => %{
        "detail" =>
          "The event's date changed since the button was drawn: the Person never saw the date they would answer for.",
        "reason" => "date_changed"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/confirm-attendance",
        confirm_attendance_request(person_id, published_version)
      )

    assert {json_response(conn, 409), confirmed_count()} == {expected_body, 0}
    assert_operation_response(conn, @confirm_attendance_operation_id)
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "POST /api/events/:event_id/confirm-attendance answers the 422 the API spec describes to an acting Person ID that #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]
      expected_confirmed_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/confirm-attendance",
          confirm_attendance_request(unquote(acting_person_id))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), confirmed_count()} ==
               {expected_pointers, expected_confirmed_count}

      assert_operation_response(conn, @confirm_attendance_operation_id)
    end
  end

  # Any participant on the roster may confirm, whatever their role in its
  # Discord server, so the request takes no Discord server context: it is
  # a field the spec does not describe, from the bot as from any client.
  for client <- [:bot, :web] do
    test "POST /api/events/:event_id/confirm-attendance answers the 422 the API spec describes, naming /server, to a Discord server the #{client} client states, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()
      declare_interest!(conn, published["event_id"], person_id)
      server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      request = Map.put(confirm_attendance_request(person_id), "server", server)
      expected_pointers = ["/server"]
      expected_confirmed_count = 0

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{published["event_id"]}/confirm-attendance", request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), confirmed_count()} ==
               {expected_pointers, expected_confirmed_count}

      assert_operation_response(conn, @confirm_attendance_operation_id)
    end
  end

  # Both clients may decline: the web app for the Person of its session,
  # the bot for the Person its interaction resolved. A Person with no
  # participation may decline as one on the roster may.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/decline-participation makes a Person Declined for #{label}, answering their participation, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()

      expected_body = %{
        "event_id" => published["event_id"],
        "person_id" => person_id,
        "status" => "declined"
      }

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(
          ~p"/api/events/#{published["event_id"]}/decline-participation",
          decline_participation_request(person_id)
        )

      assert json_response(conn, 200) == expected_body
      assert_operation_response(conn, @decline_participation_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "POST /api/events/:event_id/decline-participation answers the 404 the API spec describes to a Person who may not see the draft, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    person_id = register_person!()
    expected_declined_count = 0

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/decline-participation",
        decline_participation_request(person_id)
      )

    assert {json_response(conn, 404), declined_count()} ==
             {@not_found_body, expected_declined_count}

    assert_operation_response(conn, @decline_participation_operation_id)
  end

  # Each refusal is a reason of its own, so the bot tells the member why.
  # Only the API lets an organizer ask about their draft, which has no post
  # to click on; no story moves an event past Scheduled through the API, so
  # the stored event is put there directly.
  for {label, arrangement, reason, detail} <- [
        {"a draft's organizer", :own_draft, "not_published",
         "The event is not published: it takes no decline while it is a draft."},
        {"a participant of an event that took place", :took_place, "no_longer_open",
         "The event no longer takes a decline: it took place, is settling up, done or cancelled."},
        {"a participant who withdrew", :withdrawn, "withdrawn",
         "The Person withdrew from the event: they come back by declaring interest, while the event accepts new attendees, and cannot decline instead."}
      ] do
    test "POST /api/events/:event_id/decline-participation answers the 409 the API spec describes to #{label}, saying #{reason}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, person_id} = arrange_going(unquote(arrangement), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}
      expected_declined_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{event_id}/decline-participation",
          decline_participation_request(person_id)
        )

      assert {json_response(conn, 409), declined_count()} ==
               {expected_body, expected_declined_count}

      assert_operation_response(conn, @decline_participation_operation_id)
    end
  end

  # The status card or a confirm request drew Can't make it for the date
  # the publishing fixed; the organizer moved the date since.
  test "POST /api/events/:event_id/decline-participation answers the 409 the API spec describes to a Can't make it drawn for a date the event no longer has, saying date_changed, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    person_id = register_person!()
    declare_interest!(conn, published["event_id"], person_id)
    reschedule!(conn, published)
    published_version = 2

    expected_body = %{
      "errors" => %{
        "detail" =>
          "The event's date changed since the button was drawn: the Person never saw the date they would answer for.",
        "reason" => "date_changed"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/decline-participation",
        decline_participation_request(person_id, published_version)
      )

    assert {json_response(conn, 409), declined_count()} == {expected_body, 0}
    assert_operation_response(conn, @decline_participation_operation_id)
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "POST /api/events/:event_id/decline-participation answers the 422 the API spec describes to an acting Person ID that #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]
      expected_declined_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/decline-participation",
          decline_participation_request(unquote(acting_person_id))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), declined_count()} ==
               {expected_pointers, expected_declined_count}

      assert_operation_response(conn, @decline_participation_operation_id)
    end
  end

  # Anyone who may see the event may decline, whatever their role in its
  # Discord server, so the request takes no Discord server context: it is
  # a field the spec does not describe, from the bot as from any client.
  for client <- [:bot, :web] do
    test "POST /api/events/:event_id/decline-participation answers the 422 the API spec describes, naming /server, to a Discord server the #{client} client states, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()
      server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      request = Map.put(decline_participation_request(person_id), "server", server)
      expected_pointers = ["/server"]
      expected_declined_count = 0

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{published["event_id"]}/decline-participation", request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), declined_count()} ==
               {expected_pointers, expected_declined_count}

      assert_operation_response(conn, @decline_participation_operation_id)
    end
  end

  # Both clients may withdraw: the web app for the Person of its session,
  # the bot for the Person its interaction resolved, from the Overview
  # tab.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/withdraw makes a participant Withdrawn for #{label}, answering their participation, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()
      declare_interest!(conn, published["event_id"], person_id)

      expected_body = %{
        "event_id" => published["event_id"],
        "person_id" => person_id,
        "status" => "withdrawn"
      }

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(
          ~p"/api/events/#{published["event_id"]}/withdraw",
          withdraw_participation_request(person_id)
        )

      assert json_response(conn, 200) == expected_body
      assert_operation_response(conn, @withdraw_participation_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "POST /api/events/:event_id/withdraw answers the 404 the API spec describes to a Person who may not see the draft, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    person_id = register_person!()
    expected_withdrew_count = 0

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/withdraw",
        withdraw_participation_request(person_id)
      )

    assert {json_response(conn, 404), withdrew_count()} ==
             {@not_found_body, expected_withdrew_count}

    assert_operation_response(conn, @withdraw_participation_operation_id)
  end

  # Each refusal is a reason of its own, so the bot tells the member why.
  # Only the API lets an organizer ask about their draft, which has no post
  # to click on; no story moves an event past Scheduled through the API, so
  # the stored event is put there directly.
  for {label, arrangement, reason, detail} <- [
        {"a draft's organizer", :own_draft, "not_published",
         "The event is not published: it has no roster to withdraw from while it is a draft."},
        {"a participant of an event that took place", :took_place, "no_longer_open",
         "The event no longer takes a withdrawal: it took place, is settling up, done or cancelled."},
        {"a Person not on the roster", :not_on_roster, "not_on_roster",
         "The Person is not on the event's roster, Interested or Going, so has nothing to withdraw from."}
      ] do
    test "POST /api/events/:event_id/withdraw answers the 409 the API spec describes to #{label}, saying #{reason}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, person_id} = arrange_going(unquote(arrangement), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}
      expected_withdrew_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{event_id}/withdraw",
          withdraw_participation_request(person_id)
        )

      assert {json_response(conn, 409), withdrew_count()} ==
               {expected_body, expected_withdrew_count}

      assert_operation_response(conn, @withdraw_participation_operation_id)
    end
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "POST /api/events/:event_id/withdraw answers the 422 the API spec describes to an acting Person ID that #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]
      expected_withdrew_count = 0

      conn =
        post_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/withdraw",
          withdraw_participation_request(unquote(acting_person_id))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), withdrew_count()} ==
               {expected_pointers, expected_withdrew_count}

      assert_operation_response(conn, @withdraw_participation_operation_id)
    end
  end

  # A participant on the roster may withdraw, whatever their role in its
  # Discord server, so the request takes no Discord server context: it is
  # a field the spec does not describe, from the bot as from any client.
  for client <- [:bot, :web] do
    test "POST /api/events/:event_id/withdraw answers the 422 the API spec describes, naming /server, to a Discord server the #{client} client states, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      person_id = register_person!()
      declare_interest!(conn, published["event_id"], person_id)
      server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
      request = Map.put(withdraw_participation_request(person_id), "server", server)
      expected_pointers = ["/server"]
      expected_withdrew_count = 0

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{published["event_id"]}/withdraw", request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)

      assert {Enum.map(fields, & &1["pointer"]), withdrew_count()} ==
               {expected_pointers, expected_withdrew_count}

      assert_operation_response(conn, @withdraw_participation_operation_id)
    end
  end

  defp arrange_going(:own_draft, conn, discord_server_id) do
    organizer_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(organizer_id, discord_server_id))
      |> json_response(201)

    {drafted["event_id"], organizer_id}
  end

  defp arrange_going(:took_place, conn, discord_server_id) do
    published = publish!(conn, discord_server_id)
    person_id = register_person!()
    declare_interest!(conn, published["event_id"], person_id)
    took_place!(published["event_id"])
    {published["event_id"], person_id}
  end

  defp arrange_going(:gauging_interest, conn, discord_server_id) do
    organizer_id = register_person!()
    request = Map.put(draft_request(organizer_id, discord_server_id), "mode", "call_for_interest")
    drafted = conn |> post_json(~p"/api/events", request) |> json_response(201)

    conn
    |> post_json(
      ~p"/api/events/#{drafted["event_id"]}/publish",
      publish_request(organizer_id, nil)
    )
    |> json_response(200)

    person_id = register_person!()
    declare_interest!(conn, drafted["event_id"], person_id)
    {drafted["event_id"], person_id}
  end

  defp arrange_going(:withdrawn, conn, discord_server_id) do
    published = publish!(conn, discord_server_id)
    person_id = register_person!()
    declare_interest!(conn, published["event_id"], person_id)

    conn
    |> post_json(
      ~p"/api/events/#{published["event_id"]}/withdraw",
      withdraw_participation_request(person_id)
    )
    |> json_response(200)

    {published["event_id"], person_id}
  end

  defp arrange_going(:not_on_roster, conn, discord_server_id),
    do: {publish!(conn, discord_server_id)["event_id"], register_person!()}

  # Plug.Parsers refuses a body that is not JSON before the controller runs,
  # and Phoenix renders its 400 with ErrorJSON.
  test "POST /api/events/:event_id/publish answers a malformed JSON body with the 400 the API spec describes",
       %{conn: conn} do
    malformed_json = ~s({"acting_person_id": )
    expected_status = 400

    {_status, _headers, body} =
      assert_error_sent(expected_status, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> post(~p"/api/events/#{@event_id}/publish", malformed_json)
      end)

    assert_error_body_described(body, :post, "/api/events/{event_id}/publish", expected_status)
  end

  # The clients are built against this contract before the server carries
  # the operations out, so every answer they must handle is in it now,
  # beside the 401, 406 and 413 ServerWeb.ApiSpec adds to every operation.
  for {operation_id, method, path, expected_responses} <- [
        {"draftEvent", :post, "/api/events",
         [
           {201, "Event"},
           {400, "ErrorResponse"},
           {403, "ErrorResponse"},
           {409, "DraftEventConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"getEvent", :get, "/api/events/{event_id}",
         [
           {200, "Event"},
           {404, "ErrorResponse"},
           {422, "ValidationErrorResponse"}
         ]},
        {"publishEvent", :post, "/api/events/{event_id}/publish",
         [
           {200, "Event"},
           {400, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "PublishEventConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"declareInterest", :post, "/api/events/{event_id}/declare-interest",
         [
           {200, "Participation"},
           {400, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "DeclareInterestConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"confirmAttendance", :post, "/api/events/{event_id}/confirm-attendance",
         [
           {200, "Participation"},
           {400, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "ConfirmAttendanceConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"declineParticipation", :post, "/api/events/{event_id}/decline-participation",
         [
           {200, "Participation"},
           {400, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "DeclineParticipationConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"setPlace", :put, "/api/events/{event_id}/place",
         [
           {200, "Event"},
           {400, "ErrorResponse"},
           {403, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "SetPlaceConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"setDate", :put, "/api/events/{event_id}/date",
         [
           {200, "Event"},
           {400, "ErrorResponse"},
           {403, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "SetDateConflict"},
           {422, "ValidationErrorResponse"}
         ]},
        {"recordEventForumPost", :put, "/api/events/{event_id}/forum-post",
         [
           {200, "Event"},
           {400, "ErrorResponse"},
           {403, "ErrorResponse"},
           {404, "ErrorResponse"},
           {409, "ErrorResponse"},
           {422, "ValidationErrorResponse"}
         ]}
      ] do
    test "the API spec gives #{operation_id} every answer its clients must handle, each with its schema" do
      expected_responses = unquote(expected_responses)
      pipeline_statuses = [401, 406, 413]

      operation = Map.fetch!(ServerWeb.ApiSpec.spec().paths[unquote(path)], unquote(method))

      actual_responses =
        for {status, response} <- Enum.sort(operation.responses),
            status not in pipeline_statuses do
          %OpenApiSpex.Reference{"$ref": "#/components/schemas/" <> schema_title} =
            response.content["application/json"].schema

          {status, schema_title}
        end

      assert operation.operationId == unquote(operation_id)
      assert actual_responses == expected_responses
    end
  end

  # Both clients may cancel, neither stating a Discord server: the web app
  # for the Person of its session, the bot for the Person its interaction
  # resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/cancel cancels an organizer's published event for #{label} and answers it, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      expected_status = "cancelled"

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(
          ~p"/api/events/#{published["event_id"]}/cancel",
          cancel_request(organizer_id)
        )

      assert json_response(conn, 200)["status"] == expected_status
      assert_operation_response(conn, @cancel_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "POST /api/events/:event_id/cancel answers the 404 the API spec describes to a Person who does not organize the draft, cancelling nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    [organizer_id] = drafted["organizer_ids"]
    other_person_id = register_person!()
    expected_status = :draft

    conn =
      post_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/cancel",
        cancel_request(other_person_id)
      )

    {:ok, read} =
      Server.EventPlanning.get_event(%{
        event_id: drafted["event_id"],
        acting_person_id: organizer_id
      })

    assert {json_response(conn, 404), read.status} == {@not_found_body, expected_status}
    assert_operation_response(conn, @cancel_operation_id)
  end

  # Every reader sees a published event, but only its organizers cancel it,
  # whatever their role in its Discord server.
  test "POST /api/events/:event_id/cancel answers the 403 the API spec describes to a Person who does not organize the published event, cancelling nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    other_person_id = register_person!()

    expected_body = %{
      "errors" => %{"detail" => "Only the event's organizers may cancel it."}
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/cancel",
        cancel_request(other_person_id)
      )

    {:ok, read} =
      Server.EventPlanning.get_event(%{event_id: published["event_id"], acting_person_id: nil})

    assert {json_response(conn, 403), read.status} == {expected_body, :scheduled}
    assert_operation_response(conn, @cancel_operation_id)
  end

  # Cancelled is reachable only before Took place.
  test "POST /api/events/:event_id/cancel answers the 409 the API spec describes, saying the event took place, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    took_place!(published["event_id"])

    expected_body = %{
      "errors" => %{
        "detail" => "The event already took place: it can no longer be cancelled.",
        "reason" => "already_took_place"
      }
    }

    conn =
      post_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/cancel",
        cancel_request(organizer_id)
      )

    assert {json_response(conn, 409), cancelled_count()} == {expected_body, 0}
    assert_operation_response(conn, @cancel_operation_id)
  end

  # The bot sends only_while_draft for the cancel an organizer confirmed
  # while the event was a draft: once published, cancelling it would be
  # public, which they never agreed to.
  test "POST /api/events/:event_id/cancel answers the 409 the API spec describes, saying the event is no longer a draft, to a cancel given only while a draft, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    request = Map.put(cancel_request(organizer_id), "only_while_draft", true)

    expected_body = %{
      "errors" => %{
        "detail" =>
          "The event is no longer a draft: it was published since, and the cancel was given only while it was a draft.",
        "reason" => "no_longer_a_draft"
      }
    }

    conn = post_json(conn, ~p"/api/events/#{published["event_id"]}/cancel", request)

    assert {json_response(conn, 409), cancelled_count()} == {expected_body, 0}
    assert_operation_response(conn, @cancel_operation_id)
  end

  # The cancel an organizer confirmed while the event was a draft still
  # cancels it while it is one, privately, recording one EventCancelled.
  test "POST /api/events/:event_id/cancel cancels a draft for a cancel given only while a draft, recording one EventCancelled, as the API spec describes",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    [organizer_id] = drafted["organizer_ids"]
    request = Map.put(cancel_request(organizer_id), "only_while_draft", true)
    expected = {"cancelled", 1}

    conn = post_json(conn, ~p"/api/events/#{drafted["event_id"]}/cancel", request)

    assert {json_response(conn, 200)["status"], cancelled_count()} == expected
    assert_operation_response(conn, @cancel_operation_id)
  end

  # only_while_draft is a boolean: anything else is refused before the
  # event is read.
  test "POST /api/events/:event_id/cancel answers the 422 the API spec describes, naming /only_while_draft, to a value that is no boolean, cancelling nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    [organizer_id] = drafted["organizer_ids"]
    request = Map.put(cancel_request(organizer_id), "only_while_draft", "yes")
    expected_pointers = ["/only_while_draft"]

    conn = post_json(conn, ~p"/api/events/#{drafted["event_id"]}/cancel", request)

    %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
    assert {Enum.map(fields, & &1["pointer"]), cancelled_count()} == {expected_pointers, 0}
    assert_operation_response(conn, @cancel_operation_id)
  end

  for {label, acting_person_id} <- [
        {"no Person has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"},
        {"is a UUID but no PersonId", "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5d"}
      ] do
    test "POST /api/events/:event_id/cancel answers the 422 the API spec describes to an acting Person ID that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      expected_pointers = ["/acting_person_id"]

      conn =
        post_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/cancel",
          cancel_request(unquote(acting_person_id))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert {Enum.map(fields, & &1["pointer"]), cancelled_count()} == {expected_pointers, 0}
      assert_operation_response(conn, @cancel_operation_id)
    end
  end

  # Only the event's organizers cancel it, whatever their role in its
  # Discord server, so cancelling takes no Discord server context: it is a
  # field the spec does not describe, from the bot as from any client.
  for client <- [:bot, :web] do
    test "POST /api/events/:event_id/cancel answers the 422 the API spec describes, naming /server, to a Discord server the #{client} client states, cancelling nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      server = %{"discord_server_id" => discord_server_id, "administrator" => true}
      request = Map.put(cancel_request(organizer_id), "server", server)
      expected_pointers = ["/server"]

      conn =
        conn
        |> put_api_token(unquote(client))
        |> post_json(~p"/api/events/#{published["event_id"]}/cancel", request)

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert {Enum.map(fields, & &1["pointer"]), cancelled_count()} == {expected_pointers, 0}
      assert_operation_response(conn, @cancel_operation_id)
    end
  end

  # Both clients may set the place, neither stating a Discord server: the
  # web app for the Person of its session, the bot for the Person its
  # interaction resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "PUT /api/events/:event_id/place sets the place of an organizer's published event for #{label} and answers it, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      expected_place = "The lakeside pavilion"

      conn =
        conn
        |> put_api_token(unquote(client))
        |> put_json(
          ~p"/api/events/#{published["event_id"]}/place",
          set_place_request(organizer_id, "  The lakeside pavilion ")
        )

      assert json_response(conn, 200)["place"] == expected_place
      assert_operation_response(conn, @set_place_operation_id)
    end
  end

  # The bot sends a Set place form left empty as a null place, and another
  # client may send a blank one: both clear the place, across the spec's
  # check of a place both required and nullable.
  for {label, cleared_place} <- [{"a null place", nil}, {"a blank place", "   "}] do
    test "PUT /api/events/:event_id/place clears the place of an event that has one on #{label}, recording PlaceSet with none, as the API spec describes",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      path = ~p"/api/events/#{published["event_id"]}/place"
      put_json(conn, path, set_place_request(organizer_id, "The lakeside pavilion"))

      conn = put_json(conn, path, set_place_request(organizer_id, unquote(cleared_place)))

      assert {json_response(conn, 200)["place"], last_place_set()["place"], place_set_count()} ==
               {nil, nil, 2}

      assert_operation_response(conn, @set_place_operation_id)
    end
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  test "PUT /api/events/:event_id/place answers the 404 the API spec describes to a Person who does not organize the draft, setting no place",
       %{conn: conn, discord_server_id: discord_server_id} do
    drafted = draft!(conn, discord_server_id)
    [organizer_id] = drafted["organizer_ids"]
    other_person_id = register_person!()

    conn =
      put_json(
        conn,
        ~p"/api/events/#{drafted["event_id"]}/place",
        set_place_request(other_person_id, "The lakeside pavilion")
      )

    {:ok, read} =
      Server.EventPlanning.get_event(%{
        event_id: drafted["event_id"],
        acting_person_id: organizer_id
      })

    assert {json_response(conn, 404), read.place} == {@not_found_body, nil}
    assert_operation_response(conn, @set_place_operation_id)
  end

  # Every reader sees a published event, but only its organizers set its
  # place, whatever their role in its Discord server.
  test "PUT /api/events/:event_id/place answers the 403 the API spec describes to a Person who does not organize the published event, setting no place",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    other_person_id = register_person!()

    expected_body = %{
      "errors" => %{"detail" => "Only the event's organizers may set its place."}
    }

    conn =
      put_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/place",
        set_place_request(other_person_id, "The lakeside pavilion")
      )

    {:ok, read} =
      Server.EventPlanning.get_event(%{event_id: published["event_id"], acting_person_id: nil})

    assert {json_response(conn, 403), read.place} == {expected_body, nil}
    assert_operation_response(conn, @set_place_operation_id)
  end

  # The place is set only before Took place, and not once the event is
  # off: the conflict names which.
  for {label, reason, detail} <- [
        {"took place", "already_took_place",
         "The event already took place: its place can no longer be set."},
        {"is cancelled", "already_cancelled",
         "The event is cancelled: its place can no longer be set."}
      ] do
    test "PUT /api/events/:event_id/place answers the 409 the API spec describes, saying the event #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      move_on!(conn, published["event_id"], organizer_id, unquote(reason))

      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}

      conn =
        put_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/place",
          set_place_request(organizer_id, "The lakeside pavilion")
        )

      assert {json_response(conn, 409), place_set_count()} == {expected_body, 0}
      assert_operation_response(conn, @set_place_operation_id)
    end
  end

  # The acting Person is checked with Identity first, then the place with
  # the domain's bound, which counts the place trimmed, as kept.
  for {label, acting_person, place, pointer} <- [
        {"an acting Person ID no Person has", :unknown, "The lakeside pavilion",
         "/acting_person_id"},
        {"a place over 1024 characters", :organizer, String.duplicate("a", 1025), "/place"}
      ] do
    test "PUT /api/events/:event_id/place answers the 422 the API spec describes, naming #{pointer}, to #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      published = publish!(conn, discord_server_id)
      [organizer_id] = published["organizer_ids"]
      acting_person_id = acting_person_id(unquote(acting_person), organizer_id)
      expected_pointers = [unquote(pointer)]

      conn =
        put_json(
          conn,
          ~p"/api/events/#{published["event_id"]}/place",
          set_place_request(acting_person_id, unquote(place))
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert {Enum.map(fields, & &1["pointer"]), place_set_count()} == {expected_pointers, 0}
      assert_operation_response(conn, @set_place_operation_id)
    end
  end

  # JSON's \u0000 escape reaches the server as a NUL byte, which the spec
  # lets through and Postgres text cannot store.
  test "PUT /api/events/:event_id/place answers the 422 the API spec describes, naming /place, to a place holding U+0000, never repeating it",
       %{conn: conn, discord_server_id: discord_server_id} do
    published = publish!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    place = "Hall\u0000B"

    conn =
      put_json(
        conn,
        ~p"/api/events/#{published["event_id"]}/place",
        set_place_request(organizer_id, place)
      )

    %{"errors" => %{"fields" => [field]}} = json_response(conn, 422)

    assert {field["pointer"], field["message"] =~ "Hall", place_set_count()} ==
             {"/place", false, 0}

    assert_operation_response(conn, @set_place_operation_id)
  end

  defp put_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(path, Jason.encode!(request))
  end

  # A draft by a newly registered Person in the Discord server, published
  # in its forum channel, as the API answered it.
  defp publish!(conn, discord_server_id) do
    acting_person_id = register_person!()

    drafted =
      conn
      |> post_json(~p"/api/events", draft_request(acting_person_id, discord_server_id))
      |> json_response(201)

    conn
    |> post_json(
      ~p"/api/events/#{drafted["event_id"]}/publish",
      publish_request(acting_person_id, nil)
    )
    |> json_response(200)
  end

  # As the clients send it: a JSON body, said to be one.
  defp post_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(request))
  end

  # A draft the spec takes, as the bot sends it for a member of the Discord
  # server it names. Paris is on UTC+2 in June.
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
      "idempotency_key" => "discord-interaction:1300000000000000020"
    }
  end

  # What a client sends to publish: the acting Person, and, from the bot,
  # the Discord server the member acts in.
  defp publish_request(acting_person_id, nil = _server),
    do: %{"acting_person_id" => acting_person_id}

  defp publish_request(acting_person_id, server),
    do: %{"acting_person_id" => acting_person_id, "server" => server}

  # What a client sends to cancel: the acting Person alone.
  defp cancel_request(acting_person_id), do: %{"acting_person_id" => acting_person_id}

  # What a client sends to set the place: the acting Person and the place,
  # null or blank to clear it.
  defp set_place_request(acting_person_id, place),
    do: %{"acting_person_id" => acting_person_id, "place" => place}

  # What a client sends to declare interest: the acting Person alone.
  defp declare_interest_request(acting_person_id),
    do: %{"acting_person_id" => acting_person_id}

  # What a client sends to confirm attendance: the acting Person alone.
  defp confirm_attendance_request(acting_person_id),
    do: %{"acting_person_id" => acting_person_id}

  # From a button drawn for a scheduled event: the number of the date it
  # was drawn for.
  defp confirm_attendance_request(acting_person_id, expected_schedule_event_version),
    do: %{
      "acting_person_id" => acting_person_id,
      "expected_schedule_event_version" => expected_schedule_event_version
    }

  # The organizer of `published` moves it a week later.
  defp reschedule!(conn, published) do
    [organizer_id] = published["organizer_ids"]

    conn
    |> post_json(~p"/api/events/#{published["event_id"]}/reschedule", %{
      "acting_person_id" => organizer_id,
      "schedule" => %{
        "starts_at_local" => "2099-06-19T18:00",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180
      }
    })
    |> json_response(200)
  end

  defp decline_participation_request(acting_person_id),
    do: %{"acting_person_id" => acting_person_id}

  # From a button drawn for a scheduled event: the number of the date it
  # was drawn for.
  defp decline_participation_request(acting_person_id, expected_schedule_event_version),
    do: %{
      "acting_person_id" => acting_person_id,
      "expected_schedule_event_version" => expected_schedule_event_version
    }

  defp withdraw_participation_request(acting_person_id),
    do: %{"acting_person_id" => acting_person_id}

  # The Person Declined, as the API answers a click on Can't make it.
  defp decline_participation!(conn, event_id, person_id) do
    conn
    |> post_json(
      ~p"/api/events/#{event_id}/decline-participation",
      decline_participation_request(person_id)
    )
    |> json_response(200)
  end

  # The Person on the event's roster, Interested, as the API answers a
  # click on Interested.
  defp declare_interest!(conn, event_id, person_id) do
    conn
    |> post_json(
      ~p"/api/events/#{event_id}/declare-interest",
      declare_interest_request(person_id)
    )
    |> json_response(200)
  end

  # The forum channel a Discord server admin's /setup saved for the Discord
  # server.
  defp set_forum_channel!(discord_server_id, forum_channel_id \\ "1578694137836732426") do
    {:ok, _settings} =
      Server.DiscordIntegration.set_forum_channel(%{
        discord_server_id: discord_server_id,
        forum_channel_id: forum_channel_id
      })

    forum_channel_id
  end

  # A draft by a newly registered Person in the Discord server, as the API
  # answered it.
  defp draft!(conn, discord_server_id) do
    conn
    |> post_json(~p"/api/events", draft_request(register_person!(), discord_server_id))
    |> json_response(201)
  end

  defp deep_merge(map, changes) do
    Map.merge(map, changes, fn
      _key, %{} = value, %{} = change -> deep_merge(value, change)
      _key, _value, change -> change
    end)
  end

  # How many EventPublished the outbox holds.
  defp published_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "EventPublished"),
      :count
    )
  end

  # The stored event, Took place, with the instant it did.
  defp took_place!(event_id) do
    import Ecto.Query

    {1, nil} =
      Server.Repo.update_all(
        from(event in Server.EventPlanning.Infrastructure.EventRecord,
          where: event.id == ^event_id
        ),
        set: [status: :took_place, took_place_at: DateTime.utc_now()]
      )
  end

  # The acting Person a test names: the event's organizer, or a PersonId
  # no Person has.
  defp acting_person_id(:organizer, organizer_id), do: organizer_id
  defp acting_person_id(:unknown, _organizer_id), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # Moves the published event on past where its place can be set.
  defp move_on!(_conn, event_id, _organizer_id, "already_took_place"), do: took_place!(event_id)

  defp move_on!(conn, event_id, organizer_id, "already_cancelled") do
    conn
    |> post_json(~p"/api/events/#{event_id}/cancel", cancel_request(organizer_id))
    |> json_response(200)
  end

  # How many PlaceSet the outbox holds.
  defp place_set_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "PlaceSet"),
      :count
    )
  end

  # The payload of the last PlaceSet the outbox holds.
  defp last_place_set do
    import Ecto.Query

    Server.Repo.one(
      from row in Server.DomainEvents.OutboxRow,
        where: row.type == "PlaceSet",
        order_by: [desc: row.transaction_id, desc: row.sequence],
        limit: 1,
        select: row.payload
    )
  end

  # How many EventCancelled the outbox holds.
  defp cancelled_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "EventCancelled"),
      :count
    )
  end

  # How many InterestDeclared the outbox holds.
  defp declared_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "InterestDeclared"),
      :count
    )
  end

  # How many AttendanceConfirmed the outbox holds.
  defp declined_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "ParticipationDeclined"),
      :count
    )
  end

  defp withdrew_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "ParticipantWithdrew"),
      :count
    )
  end

  defp confirmed_count do
    import Ecto.Query

    Server.Repo.aggregate(
      from(row in Server.DomainEvents.OutboxRow, where: row.type == "AttendanceConfirmed"),
      :count
    )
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
  # and their PersonId: by default, a member no other test registers.
  defp register_person!(discord_user_id \\ unique_snowflake()) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
