defmodule Bot.Discord.Infrastructure.ServerClientDatePollTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @first_option_id "0193f1a2-7b3c-7def-8123-456789abcd11"
  @second_option_id "0193f1a2-7b3c-7def-8123-456789abcd12"

  # Two evenings by the lake, voted on until the Wednesday before, as the
  # Open date poll form reads them.
  @stated %{
    options: ["2099-06-13T18:00", "2099-06-14T18:00"],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2099-06-10T18:00",
    bump_every_day: true,
    auto_accept: false
  }
  @request %{person_id: @person_id, poll: @stated}

  # The poll as the server answers it once opened: nobody voted yet. It
  # does not say whether the clear leader is auto-accepted, as a server
  # older than the setting does not, which never accepts one.
  @poll_body JSON.encode!(%{
               "id" => @date_poll_id,
               "status" => "open",
               "closed_reason" => nil,
               "opened_at" => "2099-06-01T08:00:00Z",
               "deadline_at" => "2099-06-10T16:00:00Z",
               "duration_minutes" => 180,
               "time_zone" => "Europe/Paris",
               "bump_every_day" => true,
               "chosen_option_id" => nil,
               "options" => [
                 %{
                   "id" => @first_option_id,
                   "starts_at" => "2099-06-13T16:00:00Z",
                   "yes_count" => 0,
                   "if_needed_count" => 0
                 },
                 %{
                   "id" => @second_option_id,
                   "starts_at" => "2099-06-14T16:00:00Z",
                   "yes_count" => 0,
                   "if_needed_count" => 0
                 }
               ],
               "leader" => %{"kind" => "none"},
               "ballots" => [],
               "own_ballot" => nil
             })

  @poll %DatePoll{
    date_poll_id: @date_poll_id,
    status: "open",
    deadline_at: ~U[2099-06-10 16:00:00Z],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    bump_every_day: true,
    auto_accept: false,
    options: [
      %{
        option_id: @first_option_id,
        starts_at: ~U[2099-06-13 16:00:00Z],
        yes_count: 0,
        if_needed_count: 0
      },
      %{
        option_id: @second_option_id,
        starts_at: ~U[2099-06-14 16:00:00Z],
        yes_count: 0,
        if_needed_count: 0
      }
    ],
    leader: :none,
    own_answers: nil
  }

  # A call for interest as the server answers it while it picks a date:
  # it has no schedule.
  @picking_a_date %{
    "event_id" => @event_id,
    "discord_server_id" => "1100000000000000001",
    "status" => "picking_a_date",
    "title" => "Picnic by the lake",
    "description" => "Bring something to share.",
    "mode" => "call_for_interest",
    "schedule" => nil,
    "place" => nil,
    "forum_post" => %{
      "forum_channel_id" => "1578694137836732426",
      "post_id" => "1578694137836750001"
    },
    "organizer_ids" => [@person_id],
    "organizers" => [
      %{
        "person_id" => @person_id,
        "display_name" => "Ada",
        "discord_user_id" => "80351110224678912"
      }
    ],
    "participation_counts" => %{"going" => 0, "interested" => 2, "declined" => 0},
    "frozen" => false
  }

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  # Only the event's organizers open a poll, whatever their role in its
  # Discord server, so the member's Discord server and admin rights do not
  # go with it. Auto-accept goes only when it is on: a server older than
  # the setting refuses a poll that names it, and leaving it out is off.
  test "open_date_poll posts the acting Person and the poll as stated, a date option a start, and returns the poll opened",
       %{bypass: bypass} do
    expected_body = %{
      "acting_person_id" => @person_id,
      "options" => [
        %{"starts_at_local" => "2099-06-13T18:00"},
        %{"starts_at_local" => "2099-06-14T18:00"}
      ],
      "duration_minutes" => 180,
      "time_zone" => "Europe/Paris",
      "deadline_at_local" => "2099-06-10T18:00",
      "bump_every_day" => true
    }

    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/date-polls", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 201, @poll_body)
    end)

    result = ServerClient.open_date_poll(@event_id, @request, @answer_timeout_ms)

    assert_received {:sent, ^expected_body}
    assert result == {:ok, @poll}
  end

  test "open_date_poll asks for the clear leader to be auto-accepted when the poll as stated says so, and returns the poll saying it is",
       %{bypass: bypass} do
    request = %{@request | poll: %{@stated | auto_accept: true}}
    poll_body = @poll_body |> JSON.decode!() |> Map.put("auto_accept", true) |> JSON.encode!()
    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/date-polls", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 201, poll_body)
    end)

    result = ServerClient.open_date_poll(@event_id, request, @answer_timeout_ms)

    assert_received {:sent, %{"auto_accept" => true}}
    assert result == {:ok, %{@poll | auto_accept: true}}
  end

  # Each refusal the member can be told about gets its own reason: the
  # 409 says which conflict, machine readably, and the 422 which field it
  # refused, with the server's words, which the reply quotes; a date
  # option by its place in the list, counted from 0 as the server does.
  for {label, status, body, expected_reason} <- [
        {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
        {"a Person who does not organize the event", 403,
         ~s({"errors":{"detail":"Only the event's organizers may open a date poll."}}),
         :not_an_organizer},
        {"a draft", 409, ~s({"errors":{"detail":"A draft.","reason":"not_published"}}),
         :not_published},
        {"an event whose poll is open", 409,
         ~s({"errors":{"detail":"Open.","reason":"poll_already_open"}}), :poll_already_open},
        {"an event scheduled already", 409,
         ~s({"errors":{"detail":"Scheduled.","reason":"already_scheduled"}}), :already_scheduled},
        {"an event that already took place", 409,
         ~s({"errors":{"detail":"It took place.","reason":"already_took_place"}}),
         :already_took_place},
        {"a cancelled event", 409,
         ~s({"errors":{"detail":"It is cancelled.","reason":"already_cancelled"}}),
         :already_cancelled},
        {"a time zone it does not know", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/time_zone","message":"unknown"}]}}),
         :unknown_time_zone},
        {"a count of date options it refuses", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/options","message":"a date poll holds 2 to 25 date options"}]}}),
         {:refused_options, "a date poll holds 2 to 25 date options"}},
        {"a date option it refuses", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/options/1/starts_at_local","message":"the start is in the past"}]}}),
         {:refused_option, 1, "the start is in the past"}},
        {"a deadline it refuses", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/deadline_at_local","message":"the deadline is not before the earliest date option"}]}}),
         {:refused_deadline, "the deadline is not before the earliest date option"}},
        {"a duration it refuses", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/duration_minutes","message":"too long"}]}}),
         :refused_duration},
        {"another field refused", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/acting_person_id","message":"no Person has this ID"}]}}),
         :rejected},
        {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
        {"a conflict reason it does not know", 409,
         ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
      ] do
    test "open_date_poll gives a coarse reason and logs why when the server answers #{label}",
         %{bypass: bypass, base_url: base_url} do
      expected_reason = unquote(Macro.escape(expected_reason))

      expected_line =
        "[warning] Opening a date poll on event #{@event_id} for Person #{@person_id} " <>
          "at #{base_url} failed: "

      Bypass.expect_once(
        bypass,
        "POST",
        "/api/events/#{@event_id}/date-polls",
        &respond(&1, unquote(status), unquote(body))
      )

      {result, log} =
        with_log(fn -> ServerClient.open_date_poll(@event_id, @request, @answer_timeout_ms) end)

      assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
    end
  end

  # An event picking a date has no schedule: its cards show its current
  # date poll in the date's place, so the event is read with it, as the
  # same reader.
  for {label, person_id, expected_query} <- [
        {"a Person", @person_id, "acting_person_id=#{@person_id}"},
        {"no Person", nil, ""}
      ] do
    test "get_event reads the current date poll of an event picking a date too, for #{label}, and returns the event with it",
         %{bypass: bypass} do
      test_process = self()

      Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", fn conn ->
        respond(conn, 200, JSON.encode!(@picking_a_date))
      end)

      Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
        send(test_process, {:poll_read, conn.query_string})
        respond(conn, 200, @poll_body)
      end)

      {:ok, event} =
        ServerClient.get_event(@event_id, unquote(person_id), @answer_timeout_ms)

      assert_received {:poll_read, unquote(expected_query)}
      assert {event.status, event.date_poll} == {"picking_a_date", @poll}
    end
  end

  # Only an event picking a date shows a poll: every other read costs one
  # call, as before. No date poll route is expected, so a call to it
  # fails the test.
  test "get_event reads no date poll for an event that is not picking a date", %{bypass: bypass} do
    gauging_interest = Map.put(@picking_a_date, "status", "gauging_interest")

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", fn conn ->
      respond(conn, 200, JSON.encode!(gauging_interest))
    end)

    {:ok, event} = ServerClient.get_event(@event_id, nil, @answer_timeout_ms)

    assert {event.status, event.date_poll} == {"gauging_interest", nil}
  end

  # The brief read answers a click within Discord's 3 seconds, for a form
  # prefilled with the event's tentative date: it shows no poll, so it
  # spends no second call on one.
  test "get_event_briefly reads no date poll, even for an event picking a date", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", fn conn ->
      respond(conn, 200, JSON.encode!(@picking_a_date))
    end)

    {:ok, event} = ServerClient.get_event_briefly(@event_id)

    assert {event.status, event.date_poll} == {"picking_a_date", nil}
  end

  # A click on Open date poll reads the poll closed before, whose duration
  # and time zone its form opens with, for no Person: they are resolved
  # after the form is sent.
  test "get_date_poll_briefly reads the current date poll for no Person", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
      assert conn.query_string == ""
      respond(conn, 200, @poll_body)
    end)

    assert ServerClient.get_date_poll_briefly(@event_id) == {:ok, @poll}
  end

  # A card drawn without the poll would show an event picking a date with
  # no date options, and the handler that draws the post would count it
  # drawn: the read fails instead, as a failed read of the event does.
  for {label, status, body, expected_reason} <- [
        {"the event is hidden since", 404,
         ~s({"errors":{"detail":"Not Found","reason":"event_not_found"}}), :not_found},
        {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
        {"that the event has no poll, against its status", 404,
         ~s({"errors":{"detail":"No date poll was ever opened on the event.","reason":"no_poll"}}),
         :rejected}
      ] do
    test "get_event gives a coarse reason and logs why when the poll's read answers #{label}",
         %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Reading the date poll of event #{@event_id} for a reader acting for no " <>
          "Person at #{base_url} failed: "

      Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", fn conn ->
        respond(conn, 200, JSON.encode!(@picking_a_date))
      end)

      Bypass.expect_once(
        bypass,
        "GET",
        "/api/events/#{@event_id}/date-poll",
        &respond(&1, unquote(status), unquote(body))
      )

      {result, log} =
        with_log(fn -> ServerClient.get_event(@event_id, nil, @answer_timeout_ms) end)

      assert {result, log =~ expected_line} == {{:error, unquote(expected_reason)}, true}
    end
  end

  # The personal event view holds the event, which the Overview tab draws
  # with its poll while it picks a date.
  test "get_personal_event_view reads the current date poll of an event picking a date too, as the Person, and returns the view with it",
       %{bypass: bypass} do
    view = %{"event" => @picking_a_date, "participation_status" => nil, "roster" => []}
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/personal-view", fn conn ->
      respond(conn, 200, JSON.encode!(view))
    end)

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
      send(test_process, {:poll_read, conn.query_string})
      respond(conn, 200, @poll_body)
    end)

    {:ok, read} =
      ServerClient.get_personal_event_view(@event_id, @person_id, @answer_timeout_ms)

    assert_received {:poll_read, "acting_person_id=" <> @person_id}
    assert read.event.date_poll == @poll
  end

  # The Dates tab reads the poll of any event: one with none is no
  # failure, the tab saying so, and is not logged.
  test "get_date_poll reads the poll as the Person, with its tally, what leads and their answers",
       %{bypass: bypass} do
    test_process = self()

    voted =
      @poll_body
      |> JSON.decode!()
      |> put_in(["options", Access.at(0), "yes_count"], 2)
      |> put_in(["options", Access.at(1), "if_needed_count"], 1)
      |> Map.put("leader", %{
        "kind" => "tie",
        "option_ids" => [@first_option_id, @second_option_id]
      })
      |> Map.put("own_ballot", %{
        "person_id" => @person_id,
        "counted" => true,
        "answers" => [
          %{"option_id" => @first_option_id, "answer" => "yes"},
          %{"option_id" => @second_option_id, "answer" => "if_needed"}
        ]
      })

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
      send(test_process, {:poll_read, conn.query_string})
      respond(conn, 200, JSON.encode!(voted))
    end)

    {:ok, poll} = ServerClient.get_date_poll(@event_id, @person_id)

    assert_received {:poll_read, "acting_person_id=" <> @person_id}

    assert {Enum.map(poll.options, &{&1.yes_count, &1.if_needed_count}), poll.leader,
            poll.own_answers} ==
             {[{2, 0}, {0, 1}], {:tie, [@first_option_id, @second_option_id]},
              %{@first_option_id => :yes, @second_option_id => :if_needed}}
  end

  # A ballot the tally leaves out, its voter off the roster, is one all the
  # same: they have voted, should they come back.
  test "get_date_poll reads who has voted, counted or not", %{bypass: bypass} do
    other_voter_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"

    voted =
      @poll_body
      |> JSON.decode!()
      |> Map.put(
        "ballots",
        for {voter_id, counted?} <- [{@person_id, true}, {other_voter_id, false}] do
          %{
            "person_id" => voter_id,
            "counted" => counted?,
            "answers" => [
              %{"option_id" => @first_option_id, "answer" => "yes"},
              %{"option_id" => @second_option_id, "answer" => "no"}
            ]
          }
        end
      )

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
      respond(conn, 200, JSON.encode!(voted))
    end)

    {:ok, poll} = ServerClient.get_date_poll(@event_id, nil)

    assert poll.voter_ids == [@person_id, other_voter_id]
  end

  test "get_date_poll answers :no_poll for an event with none, logging nothing", %{bypass: bypass} do
    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
      respond(
        conn,
        404,
        ~s({"errors":{"detail":"No date poll was ever opened on the event.","reason":"no_poll"}})
      )
    end)

    {result, log} = with_log(fn -> ServerClient.get_date_poll(@event_id, @person_id) end)

    assert {result, log} == {{:error, :no_poll}, ""}
  end

  test "get_date_poll reads a clear leader", %{bypass: bypass} do
    led =
      @poll_body
      |> JSON.decode!()
      |> Map.put("leader", %{"kind" => "clear_leader", "option_id" => @second_option_id})

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/date-poll", fn conn ->
      respond(conn, 200, JSON.encode!(led))
    end)

    assert {:ok, %DatePoll{leader: {:clear_leader, @second_option_id}}} =
             ServerClient.get_date_poll(@event_id, @person_id)
  end

  # The dropdown's whole ballot, a date option selected yes and the
  # others no, put as the spec describes it.
  test "vote_on_date_poll puts the acting Person and their answers, and returns the poll",
       %{bypass: bypass} do
    test_process = self()

    expected_body = %{
      "acting_person_id" => @person_id,
      "answers" => [
        %{"option_id" => @first_option_id, "answer" => "yes"},
        %{"option_id" => @second_option_id, "answer" => "no"}
      ]
    }

    Bypass.expect_once(bypass, "PUT", "/api/events/#{@event_id}/date-poll/ballot", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 200, @poll_body)
    end)

    result =
      ServerClient.vote_on_date_poll(
        @event_id,
        %{person_id: @person_id, answers: [{@first_option_id, :yes}, {@second_option_id, :no}]},
        @answer_timeout_ms
      )

    assert_received {:sent, ^expected_body}
    assert result == {:ok, @poll}
  end

  # Each refusal the member is told about gets its own reason; a ballot
  # the server refuses as not its current poll's is one drawn for a poll
  # replaced since.
  for {label, status, body, expected_reason} <- [
        {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
        {"a draft", 409, ~s({"errors":{"detail":"A draft.","reason":"not_published"}}),
         :not_published},
        {"an event no longer open", 409,
         ~s({"errors":{"detail":"Over.","reason":"no_longer_open"}}), :no_longer_open},
        {"an event with no poll", 409, ~s({"errors":{"detail":"None.","reason":"no_poll"}}),
         :no_poll},
        {"a closed poll", 409, ~s({"errors":{"detail":"Closed.","reason":"poll_closed"}}),
         :poll_closed},
        {"a Person off the roster", 409,
         ~s({"errors":{"detail":"Off.","reason":"not_on_roster"}}), :not_on_roster},
        {"a date option of another poll", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/answers/1/option_id","message":"the date option is not one of the poll's"}]}}),
         :poll_changed},
        {"a date option of the poll left out", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/answers","message":"the ballot leaves out a date option of the poll"}]}}),
         :poll_changed},
        {"another field refused", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/acting_person_id","message":"no Person has this ID"}]}}),
         :rejected},
        {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
        {"a conflict reason it does not know", 409,
         ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
      ] do
    test "vote_on_date_poll gives a coarse reason and logs why when the server answers #{label}",
         %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Voting on the date poll of event #{@event_id} for Person #{@person_id} " <>
          "at #{base_url} failed: "

      Bypass.expect_once(
        bypass,
        "PUT",
        "/api/events/#{@event_id}/date-poll/ballot",
        &respond(&1, unquote(status), unquote(body))
      )

      {result, log} =
        with_log(fn ->
          ServerClient.vote_on_date_poll(
            @event_id,
            %{
              person_id: @person_id,
              answers: [{@first_option_id, :yes}, {@second_option_id, :no}]
            },
            @answer_timeout_ms
          )
        end)

      assert {result, log =~ expected_line} == {{:error, unquote(expected_reason)}, true}
    end
  end

  # The poll as it is afterwards, closed by this call or by whatever closed
  # it first, which the server answers alike.
  test "close_date_poll posts the acting Person and the poll to close, and returns the poll, closed",
       %{bypass: bypass} do
    test_process = self()
    date_poll_id = @poll.date_poll_id
    expected_body = %{"acting_person_id" => @person_id, "date_poll_id" => date_poll_id}

    closed_body =
      @poll_body
      |> JSON.decode!()
      |> Map.merge(%{"status" => "closed", "closed_reason" => "organizer"})
      |> JSON.encode!()

    Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/date-poll/close", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 200, closed_body)
    end)

    result =
      ServerClient.close_date_poll(@event_id, date_poll_id, @person_id, @answer_timeout_ms)

    assert_received {:sent, ^expected_body}
    assert result == {:ok, %{@poll | status: "closed"}}
  end

  # Each refusal the organizer is told about gets its own reason.
  for {label, status, body, expected_reason} <- [
        {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
        {"a Person who does not organize the event", 403,
         ~s({"errors":{"detail":"Only the event's organizers may close its date poll."}}),
         :not_an_organizer},
        {"a draft", 409, ~s({"errors":{"detail":"A draft.","reason":"not_published"}}),
         :not_published},
        {"an event with no poll", 409, ~s({"errors":{"detail":"None.","reason":"no_poll"}}),
         :no_poll},
        {"a poll replaced since", 409,
         ~s({"errors":{"detail":"Another one.","reason":"poll_changed"}}), :poll_changed},
        {"a field refused", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/acting_person_id","message":"no Person has this ID"}]}}),
         :rejected},
        {"that it has not built the operation", 501,
         ~s({"errors":{"detail":"This operation is not built yet."}}), :unavailable},
        {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
        {"a conflict reason it does not know", 409,
         ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
      ] do
    test "close_date_poll gives a coarse reason and logs why when the server answers #{label}",
         %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Closing the date poll #{@poll.date_poll_id} of event #{@event_id} for Person #{@person_id} " <>
          "at #{base_url} failed: "

      Bypass.expect_once(
        bypass,
        "POST",
        "/api/events/#{@event_id}/date-poll/close",
        &respond(&1, unquote(status), unquote(body))
      )

      {result, log} =
        with_log(fn ->
          ServerClient.close_date_poll(
            @event_id,
            @poll.date_poll_id,
            @person_id,
            @answer_timeout_ms
          )
        end)

      assert {result, log =~ expected_line} == {{:error, unquote(expected_reason)}, true}
    end
  end

  # The event as it is afterwards, scheduled with the date option's start.
  test "pick_date posts the acting Person and the date option picked, and returns the event, scheduled",
       %{bypass: bypass} do
    test_process = self()
    expected_body = %{"acting_person_id" => @person_id, "option_id" => @second_option_id}

    schedule = %{
      "starts_at" => "2099-06-14T16:00:00Z",
      "ends_at" => "2099-06-14T19:00:00Z",
      "time_zone" => "Europe/Paris",
      "duration_minutes" => 180,
      "tentative" => false
    }

    scheduled_body =
      @picking_a_date
      |> Map.merge(%{"status" => "scheduled", "schedule" => schedule})
      |> JSON.encode!()

    expected_schedule = %EventSchedule{
      starts_at: ~U[2099-06-14 16:00:00Z],
      ends_at: ~U[2099-06-14 19:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 180,
      tentative: false
    }

    Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/date-poll/pick", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 200, scheduled_body)
    end)

    {:ok, event} =
      ServerClient.pick_date(@event_id, @second_option_id, @person_id, @answer_timeout_ms)

    assert_received {:sent, ^expected_body}

    assert {event.event_id, event.status, event.schedule} ==
             {@event_id, "scheduled", expected_schedule}
  end

  # Each refusal the organizer is told about gets its own reason. A date
  # option the current poll does not have is one of a poll replaced since
  # the dropdown was drawn.
  for {label, status, body, expected_reason} <- [
        {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
        {"a Person who does not organize the event", 403,
         ~s({"errors":{"detail":"Only the event's organizers may pick its date."}}),
         :not_an_organizer},
        {"a draft", 409, ~s({"errors":{"detail":"A draft.","reason":"not_published"}}),
         :not_published},
        {"an event with no poll", 409, ~s({"errors":{"detail":"None.","reason":"no_poll"}}),
         :no_poll},
        {"a scheduled event", 409,
         ~s({"errors":{"detail":"Scheduled.","reason":"already_scheduled"}}), :already_scheduled},
        {"an event that took place", 409,
         ~s({"errors":{"detail":"Over.","reason":"already_took_place"}}), :already_took_place},
        {"a cancelled event", 409, ~s({"errors":{"detail":"Off.","reason":"already_cancelled"}}),
         :already_cancelled},
        {"a date option whose start has passed", 409,
         ~s({"errors":{"detail":"Passed.","reason":"option_passed"}}), :option_passed},
        {"a date option of another poll", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/option_id","message":"the date option is not one of the current poll's"}]}}),
         :poll_changed},
        {"another field refused", 422,
         ~s({"errors":{"detail":"Unprocessable Entity","fields":[{"pointer":"/acting_person_id","message":"no Person has this ID"}]}}),
         :rejected},
        {"that it has not built the operation", 501,
         ~s({"errors":{"detail":"This operation is not built yet."}}), :unavailable},
        {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
        {"a conflict reason it does not know", 409,
         ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
      ] do
    test "pick_date gives a coarse reason and logs why when the server answers #{label}",
         %{bypass: bypass, base_url: base_url} do
      expected_line =
        "[warning] Picking the date of event #{@event_id} for Person #{@person_id} " <>
          "at #{base_url} failed: "

      Bypass.expect_once(
        bypass,
        "POST",
        "/api/events/#{@event_id}/date-poll/pick",
        &respond(&1, unquote(status), unquote(body))
      )

      {result, log} =
        with_log(fn ->
          ServerClient.pick_date(@event_id, @first_option_id, @person_id, @answer_timeout_ms)
        end)

      assert {result, log =~ expected_line} == {{:error, unquote(expected_reason)}, true}
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
