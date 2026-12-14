defmodule ServerWeb.DatePollControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias OpenApiSpex.Reference
  alias ServerWeb.ApiSpec

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"
  # The date poll's operations are in the contract before the stories that
  # build them: until then each answers that it is not built yet, which a
  # client can tell from every answer the built operation will give.
  @not_built_body %{"errors" => %{"detail" => "This operation is not built yet."}}

  describe "getDatePoll" do
    @operation_id "getDatePoll"

    for {label, query} <- [{"a Person", %{"acting_person_id" => @person_id}}, {"no Person", %{}}] do
      test "GET /api/events/:event_id/date-poll, not built yet, answers #{label} the 501 the API spec describes",
           %{conn: conn} do
        conn = get(conn, ~p"/api/events/#{@event_id}/date-poll", unquote(Macro.escape(query)))

        assert json_response(conn, 501) == @not_built_body
        assert_operation_response(conn, @operation_id)
      end
    end

    test "answers the event's current poll as the DatePoll schema describes it" do
      expected_ref = "#/components/schemas/DatePoll"

      assert response_schema_ref(@operation_id, 200) == expected_ref
    end

    # The 404 of an event with no poll is not the 404 of an event the reader
    # may not see, nor that of a server older than the operation: the reason
    # tells them apart.
    test "tells an event with no poll from an event the reader may not see by its 404's reason" do
      expected_reasons = ["event_not_found", "no_poll"]

      assert error_reasons(@operation_id, 404) == expected_reasons
    end
  end

  describe "openDatePoll" do
    @operation_id "openDatePoll"
    # Two evenings by the lake, voted on until the Wednesday before.
    @open_request %{
      "acting_person_id" => @person_id,
      "options" => [
        %{"starts_at_local" => "2099-06-13T18:00"},
        %{"starts_at_local" => "2099-06-14T18:00"}
      ],
      "duration_minutes" => 180,
      "time_zone" => "Europe/Paris",
      "deadline_at_local" => "2099-06-10T18:00",
      "bump_every_day" => false
    }

    for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
      test "POST /api/events/:event_id/date-polls, not built yet, answers #{label} the 501 the API spec describes",
           %{conn: conn} do
        conn =
          conn
          |> put_api_token(unquote(client))
          |> post_json(~p"/api/events/#{@event_id}/date-polls", @open_request)

        assert json_response(conn, 501) == @not_built_body
        assert_operation_response(conn, @operation_id)
      end
    end

    # A poll holds 2 to 25 date options, a form line each.
    for {label, option_count} <- [{"the fewest, 2", 2}, {"the most, 25", 25}] do
      test "takes #{label} date options", %{conn: conn} do
        request = Map.put(@open_request, "options", options(unquote(option_count)))

        conn = post_json(conn, ~p"/api/events/#{@event_id}/date-polls", request)

        assert json_response(conn, 501) == @not_built_body
      end
    end

    for {label, field, value, pointer} <- [
          {"a single date option", "options", [%{"starts_at_local" => "2099-06-13T18:00"}],
           "/options"},
          {"26 date options", "options",
           for(minute <- 10..35, do: %{"starts_at_local" => "2099-07-01T18:#{minute}"}),
           "/options"},
          {"a date option that is not a time on the wall clock", "options",
           [%{"starts_at_local" => "2099-06-13T18:00"}, %{"starts_at_local" => "Sunday at six"}],
           "/options/1/starts_at_local"},
          {"a deadline that is not a time on the wall clock", "deadline_at_local",
           "2099-06-10T18:00:00Z", "/deadline_at_local"},
          {"a duration of no minute", "duration_minutes", 0, "/duration_minutes"},
          {"a bump setting that is not a flag", "bump_every_day", "daily", "/bump_every_day"},
          {"a field the spec does not describe, such as auto-accept before its story",
           "auto_accept", true, "/auto_accept"}
        ] do
      test "POST /api/events/:event_id/date-polls answers the 422 the API spec describes, naming #{pointer}, to #{label}",
           %{conn: conn} do
        expected_pointers = [unquote(pointer)]
        request = Map.put(@open_request, unquote(field), unquote(Macro.escape(value)))

        conn = post_json(conn, ~p"/api/events/#{@event_id}/date-polls", request)

        assert pointers(json_response(conn, 422)) == expected_pointers
        assert_operation_response(conn, @operation_id)
      end
    end

    for field <- Map.keys(@open_request) do
      test "POST /api/events/:event_id/date-polls answers a 422 naming /#{field} to a request without it",
           %{conn: conn} do
        expected_pointers = ["/" <> unquote(field)]
        request = Map.delete(@open_request, unquote(field))

        conn = post_json(conn, ~p"/api/events/#{@event_id}/date-polls", request)

        assert pointers(json_response(conn, 422)) == expected_pointers
      end
    end

    test "answers the poll opened, created, as getDatePoll answers it" do
      expected_ref = "#/components/schemas/DatePoll"

      assert response_schema_ref(@operation_id, 201) == expected_ref
    end

    # A poll is opened on an event gauging interest, or picking a date with
    # its poll closed.
    test "names in a 409 of its own why no poll can be opened" do
      expected_reasons = [
        "not_published",
        "poll_already_open",
        "already_scheduled",
        "already_took_place",
        "already_cancelled"
      ]

      assert {response_schema_ref(@operation_id, 409), error_reasons(@operation_id, 409)} ==
               {"#/components/schemas/OpenDatePollConflict", expected_reasons}
    end

    # As setDate: an event the acting Person may not see is not found, and
    # only its organizers open a poll.
    test "answers a Person who may not see the event, and one who does not organize it, as setDate does" do
      statuses = [403, 404]

      assert Map.take(response_schema_refs(@operation_id), statuses) ==
               Map.take(response_schema_refs("setDate"), statuses)
    end
  end

  describe "voteOnDatePoll" do
    @operation_id "voteOnDatePoll"
    @saturday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"
    @sunday_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03"
    # A whole ballot: one answer for every date option of the poll.
    @vote_request %{
      "acting_person_id" => @person_id,
      "answers" => [
        %{"option_id" => @saturday_id, "answer" => "yes"},
        %{"option_id" => @sunday_id, "answer" => "if_needed"}
      ]
    }

    for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
      test "PUT /api/events/:event_id/date-poll/ballot, not built yet, answers #{label} the 501 the API spec describes",
           %{conn: conn} do
        conn =
          conn
          |> put_api_token(unquote(client))
          |> put_json(~p"/api/events/#{@event_id}/date-poll/ballot", @vote_request)

        assert json_response(conn, 501) == @not_built_body
        assert_operation_response(conn, @operation_id)
      end
    end

    # Discord's dropdown gives yes or no; the web grid, if needed too.
    for answer <- ["yes", "if_needed", "no"] do
      test "takes the answer #{answer}", %{conn: conn} do
        request = put_in(@vote_request, ["answers", Access.at(0), "answer"], unquote(answer))

        conn = put_json(conn, ~p"/api/events/#{@event_id}/date-poll/ballot", request)

        assert json_response(conn, 501) == @not_built_body
      end
    end

    for {label, answers, pointer} <- [
          {"an answer other than yes, if_needed or no",
           [
             %{"option_id" => @saturday_id, "answer" => "maybe"},
             %{"option_id" => @sunday_id, "answer" => "no"}
           ], "/answers/0/answer"},
          {"an answer that names no date option",
           [%{"option_id" => @saturday_id, "answer" => "yes"}, %{"answer" => "no"}],
           "/answers/1/option_id"},
          {"a date option with no answer",
           [%{"option_id" => @saturday_id, "answer" => "yes"}, %{"option_id" => @sunday_id}],
           "/answers/1/answer"},
          {"a ballot of one answer, fewer than any poll's date options",
           [%{"option_id" => @saturday_id, "answer" => "yes"}], "/answers"}
        ] do
      test "PUT /api/events/:event_id/date-poll/ballot answers the 422 the API spec describes, naming #{pointer}, to #{label}",
           %{conn: conn} do
        expected_pointers = [unquote(pointer)]
        request = Map.put(@vote_request, "answers", unquote(Macro.escape(answers)))

        conn = put_json(conn, ~p"/api/events/#{@event_id}/date-poll/ballot", request)

        assert pointers(json_response(conn, 422)) == expected_pointers
        assert_operation_response(conn, @operation_id)
      end
    end

    for field <- Map.keys(@vote_request) do
      test "PUT /api/events/:event_id/date-poll/ballot answers a 422 naming /#{field} to a request without it",
           %{conn: conn} do
        expected_pointers = ["/" <> unquote(field)]
        request = Map.delete(@vote_request, unquote(field))

        conn = put_json(conn, ~p"/api/events/#{@event_id}/date-poll/ballot", request)

        assert pointers(json_response(conn, 422)) == expected_pointers
      end
    end

    test "answers the poll voted on as getDatePoll answers it" do
      assert response_schema_ref(@operation_id, 200) ==
               response_schema_ref("getDatePoll", 200)
    end

    # Refused in this order; a Person off the roster is told to click
    # Interested first.
    test "names in a 409 of its own why the vote is not taken" do
      expected_reasons = [
        "not_published",
        "no_longer_open",
        "no_poll",
        "poll_closed",
        "not_on_roster"
      ]

      assert {response_schema_ref(@operation_id, 409), error_reasons(@operation_id, 409)} ==
               {"#/components/schemas/VoteOnDatePollConflict", expected_reasons}
    end

    # Anyone who may see the event may try to vote: a Person off the roster
    # is refused by a 409 that says so, never by a 403.
    test "answers a Person who may not see the event as setDate does, and forbids nobody" do
      expected_not_found_ref = response_schema_ref("setDate", 404)

      refs = response_schema_refs(@operation_id)

      assert {refs[404], refs[403]} == {expected_not_found_ref, nil}
    end
  end

  describe "closeDatePoll" do
    @operation_id "closeDatePoll"
    @close_request %{"acting_person_id" => @person_id}

    for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
      test "POST /api/events/:event_id/date-poll/close, not built yet, answers #{label} the 501 the API spec describes",
           %{conn: conn} do
        conn =
          conn
          |> put_api_token(unquote(client))
          |> post_json(~p"/api/events/#{@event_id}/date-poll/close", @close_request)

        assert json_response(conn, 501) == @not_built_body
        assert_operation_response(conn, @operation_id)
      end
    end

    # Closing early picks nothing: a date option named here would be taken
    # for a pick the operation does not make.
    for {label, request, pointer} <- [
          {"a request that names no acting Person", %{}, "/acting_person_id"},
          {"a request that names a date option, as a pick does",
           Map.put(@close_request, "option_id", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"),
           "/option_id"}
        ] do
      test "POST /api/events/:event_id/date-poll/close answers the 422 the API spec describes, naming #{pointer}, to #{label}",
           %{conn: conn} do
        expected_pointers = [unquote(pointer)]

        conn =
          post_json(
            conn,
            ~p"/api/events/#{@event_id}/date-poll/close",
            unquote(Macro.escape(request))
          )

        assert pointers(json_response(conn, 422)) == expected_pointers
        assert_operation_response(conn, @operation_id)
      end
    end

    test "answers the poll closed as getDatePoll answers it" do
      assert response_schema_ref(@operation_id, 200) ==
               response_schema_ref("getDatePoll", 200)
    end

    # A poll closed already is answered as it is, so it is no conflict.
    test "names in a 409 of its own why no poll is closed" do
      expected_reasons = ["not_published", "no_poll"]

      assert {response_schema_ref(@operation_id, 409), error_reasons(@operation_id, 409)} ==
               {"#/components/schemas/CloseDatePollConflict", expected_reasons}
    end

    test "answers a Person who may not see the event, and one who does not organize it, as setDate does" do
      statuses = [403, 404]

      assert Map.take(response_schema_refs(@operation_id), statuses) ==
               Map.take(response_schema_refs("setDate"), statuses)
    end
  end

  describe "pickDate" do
    @operation_id "pickDate"
    @option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"
    @pick_request %{"acting_person_id" => @person_id, "option_id" => @option_id}

    for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
      test "POST /api/events/:event_id/date-poll/pick, not built yet, answers #{label} the 501 the API spec describes",
           %{conn: conn} do
        conn =
          conn
          |> put_api_token(unquote(client))
          |> post_json(~p"/api/events/#{@event_id}/date-poll/pick", @pick_request)

        assert json_response(conn, 501) == @not_built_body
        assert_operation_response(conn, @operation_id)
      end
    end

    # A pick names one of the poll's date options by its ID: a date stated
    # freely is a set date, another operation.
    for {label, request, pointer} <- [
          {"a request that names no date option", Map.delete(@pick_request, "option_id"),
           "/option_id"},
          {"a request that names no acting Person", Map.delete(@pick_request, "acting_person_id"),
           "/acting_person_id"},
          {"a date option named by anything but its ID",
           Map.put(@pick_request, "option_id", "2099-06-13T18:00"), "/option_id"},
          {"a request that states a date, as a set date does",
           Map.put(@pick_request, "schedule", %{"starts_at_local" => "2099-06-13T18:00"}),
           "/schedule"}
        ] do
      test "POST /api/events/:event_id/date-poll/pick answers the 422 the API spec describes, naming #{pointer}, to #{label}",
           %{conn: conn} do
        expected_pointers = [unquote(pointer)]

        conn =
          post_json(
            conn,
            ~p"/api/events/#{@event_id}/date-poll/pick",
            unquote(Macro.escape(request))
          )

        assert pointers(json_response(conn, 422)) == expected_pointers
        assert_operation_response(conn, @operation_id)
      end
    end

    # The pick schedules the event, so it answers what a set date answers.
    test "answers the event, scheduled, as setDate answers it" do
      assert response_schema_ref(@operation_id, 200) == response_schema_ref("setDate", 200)
    end

    test "names in a 409 of its own why no date is picked" do
      expected_reasons = [
        "not_published",
        "no_poll",
        "already_scheduled",
        "already_took_place",
        "already_cancelled",
        "option_passed"
      ]

      assert {response_schema_ref(@operation_id, 409), error_reasons(@operation_id, 409)} ==
               {"#/components/schemas/PickDateConflict", expected_reasons}
    end

    test "answers a Person who may not see the event, and one who does not organize it, as setDate does" do
      statuses = [403, 404]

      assert Map.take(response_schema_refs(@operation_id), statuses) ==
               Map.take(response_schema_refs("setDate"), statuses)
    end
  end

  # The reference of the schema the spec gives the JSON body of `status` in
  # the operation.
  defp response_schema_ref(operation_id, status) do
    %Reference{"$ref": ref} =
      operation(operation_id).responses[status].content["application/json"].schema

    ref
  end

  # The machine-readable reasons the spec lists for `status` in the operation.
  defp error_reasons(operation_id, status) do
    spec = ApiSpec.spec()
    "#/components/schemas/" <> title = response_schema_ref(operation_id, status)

    spec.components.schemas[title].properties.errors.properties.reason.enum
  end

  # The reference of the schema of every JSON answer of the operation, by
  # status.
  defp response_schema_refs(operation_id) do
    for {status, %OpenApiSpex.Response{content: %{"application/json" => media_type}}} <-
          operation(operation_id).responses,
        into: %{} do
      %Reference{"$ref": ref} = media_type.schema
      {status, ref}
    end
  end

  # `count` date options a minute apart, as a request states them.
  defp options(count) do
    for minute <- 10..(9 + count), do: %{"starts_at_local" => "2099-07-01T18:#{minute}"}
  end

  defp pointers(%{"errors" => %{"fields" => fields}}), do: Enum.map(fields, & &1["pointer"])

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

  defp operation(operation_id) do
    [operation] =
      for {_path, item} <- ApiSpec.spec().paths,
          {_method, %OpenApiSpex.Operation{operationId: ^operation_id} = operation} <-
            Map.from_struct(item),
          do: operation

    operation
  end
end
