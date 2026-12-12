defmodule Bot.Discord.Infrastructure.ServerClientEventsTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # An event as the server answers it: a draft starting at 19:30 in Paris
  # (UTC+1 in March), for two and a half hours.
  @event_body JSON.encode!(%{
                "event_id" => @event_id,
                "discord_server_id" => "1100000000000000001",
                "status" => "draft",
                "title" => "Picnic by the lake",
                "description" => "Bring something to share.",
                "mode" => "fixed_date",
                "schedule" => %{
                  "starts_at" => "2027-03-14T18:30:00Z",
                  "ends_at" => "2027-03-14T21:00:00Z",
                  "time_zone" => "Europe/Paris",
                  "duration_minutes" => 150,
                  "tentative" => false
                },
                "forum_post" => nil,
                "organizer_ids" => [@person_id],
                "organizers" => [
                  %{
                    "person_id" => @person_id,
                    "display_name" => "Ada",
                    "discord_user_id" => "80351110224678912"
                  }
                ],
                "participation_counts" => %{"interested" => 0, "going" => 0, "declined" => 0},
                "frozen" => false
              })

  @expected_event %Event{
    event_id: @event_id,
    title: "Picnic by the lake",
    description: "Bring something to share.",
    status: "draft",
    mode: :fixed_date,
    schedule: %EventSchedule{
      starts_at: ~U[2027-03-14 18:30:00Z],
      ends_at: ~U[2027-03-14 21:00:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 150
    },
    discord_server_id: "1100000000000000001",
    forum_post: nil,
    organizers: [
      %EventOrganizer{
        person_id: @person_id,
        display_name: "Ada",
        discord_user_id: "80351110224678912"
      }
    ]
  }

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "draft_event" do
    test "posts the draft for the acting Person and returns the event the server drafted", %{
      bypass: bypass
    } do
      expected_body = %{
        "acting_person_id" => @person_id,
        "server" => %{"discord_server_id" => "1100000000000000001", "administrator" => false},
        "title" => "Picnic by the lake",
        "description" => "Bring something to share.",
        "mode" => "fixed_date",
        "schedule" => %{
          "starts_at_local" => "2027-03-14T19:30",
          "time_zone" => "Europe/Paris",
          "duration_minutes" => 150
        },
        "idempotency_key" => "discord-interaction:1300000000000000020"
      }

      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/events", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 201, @event_body)
      end)

      result = ServerClient.draft_event(draft_request())

      assert_received {:sent, ^expected_body}
      assert result == {:ok, @expected_event}
    end
  end

  # A call for interest with no date has a null schedule: the key is
  # required, so it is sent, not left out.
  test "draft_event posts a call for interest with a null schedule", %{bypass: bypass} do
    request =
      draft_request()
      |> put_in([:draft, :mode], :call_for_interest)
      |> put_in([:draft, :schedule], nil)

    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/events", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 201, @event_body)
    end)

    _result = ServerClient.draft_event(request)

    assert_received {:sent, %{"schedule" => nil}}
  end

  # A Draft again form names the draft it drafts again from, so the server
  # gives the new draft its place, which the form cannot carry.
  test "draft_event posts the draft a Draft again form drafts again from", %{bypass: bypass} do
    source_id = "0193f1a2-0000-7def-8123-456789abcdef"
    request = Map.put(draft_request(), :drafted_again_from, source_id)
    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/events", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 201, @event_body)
    end)

    _result = ServerClient.draft_event(request)

    assert_received {:sent, %{"drafted_again_from" => ^source_id}}
  end

  # A New event form names no draft. The key is left out, not sent as
  # null, so a server older than the field, which takes none it does not
  # describe, still drafts the submissions of the New event and Call for
  # interest forms.
  test "draft_event leaves out the draft drafted again from for a new event", %{bypass: bypass} do
    absent_key = "drafted_again_from"
    request = Map.put(draft_request(), :drafted_again_from, nil)
    test_process = self()

    Bypass.expect_once(bypass, "POST", "/api/events", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:sent, JSON.decode!(body)})
      respond(conn, 201, @event_body)
    end)

    _result = ServerClient.draft_event(request)

    assert_received {:sent, body}
    refute Map.has_key?(body, absent_key)
  end

  # The reply tells the member what to do from the reason, so a refusal of
  # each rule the member can put right has its own; the server's words on
  # a refused start say whether it is past or skipped by the zone's clocks.
  describe "draft_event gives a coarse reason and logs why the server refused" do
    for {label, pointer, message, expected_reason} <- [
          {"a title that is only spaces", "/title", "a title cannot be only whitespace",
           :blank_title},
          {"a time zone it does not know", "/schedule/time_zone",
           "a time zone is an IANA time zone name, such as Europe/Paris", :unknown_time_zone},
          {"a start in the past", "/schedule/starts_at_local", "the start is in the past",
           {:refused_start, "the start is in the past"}},
          {"a reused idempotency key", "/idempotency_key",
           "this idempotency key was used for another draft", :rejected}
        ] do
      test "when it refuses #{label} with a 422", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(Macro.escape(expected_reason))
        body = validation_body(unquote(pointer), unquote(message))

        expected_line =
          "[warning] Drafting an event for Person #{@person_id} at #{base_url} failed: " <>
            "it answered with status 422"

        Bypass.expect_once(bypass, "POST", "/api/events", &respond(&1, 422, body))

        {result, log} = with_log(fn -> ServerClient.draft_event(draft_request()) end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    # No Discord server admin ran /setup in the Discord server yet: the reply
    # says who must, so the refusal has its own reason. Retrying would get
    # the same answer.
    test "when it refuses a Discord server with no forum channel with a 409",
         %{bypass: bypass, base_url: base_url} do
      expected_reason = :no_forum_channel
      body = ~s({"errors":{"detail":"No forum channel.","reason":"no_forum_channel"}})

      expected_line =
        "[warning] Drafting an event for Person #{@person_id} at #{base_url} failed: " <>
          "it answered with status 409"

      Bypass.expect_once(bypass, "POST", "/api/events", &respond(&1, 409, body))

      {result, log} = with_log(fn -> ServerClient.draft_event(draft_request()) end)

      assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
    end

    for {label, status, body, expected_cause} <- [
          {"the bot's API token", 401, ~s({"errors":{"detail":"Unauthorized"}}),
           "the server rejected the bot's API token (401)"},
          {"a Discord server from the bot", 403, ~s({"errors":{"detail":"Forbidden"}}),
           "it answered with status 403"},
          {"nothing, answering a body it does not expect", 201, ~s({"event_id":"x"}),
           "its answer is not the Event the API spec describes"}
        ] do
      test "when it refuses #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = :rejected

        expected_line =
          "[warning] Drafting an event for Person #{@person_id} at #{base_url} failed: " <>
            unquote(expected_cause)

        Bypass.expect_once(
          bypass,
          "POST",
          "/api/events",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} = with_log(fn -> ServerClient.draft_event(draft_request()) end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end
  end

  # A first attempt that failed on the server's side may still have
  # committed; the same key makes the retry draft once either way.
  @tag :capture_log
  test "draft_event tries once more with the same key when the server fails, returning the event the retry got",
       %{bypass: bypass} do
    test_process = self()
    answers = [{503, ~s({"errors":{"detail":"Service Unavailable"}})}, {201, @event_body}]
    {:ok, answers} = Agent.start_link(fn -> answers end)

    Bypass.expect(bypass, "POST", "/api/events", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_process, {:key, JSON.decode!(body)["idempotency_key"]})
      {status, answer} = Agent.get_and_update(answers, fn [next | later] -> {next, later} end)
      respond(conn, status, answer)
    end)

    result = ServerClient.draft_event(draft_request())

    assert_received {:key, first_key}
    assert_received {:key, ^first_key}
    assert result == {:ok, @expected_event}
  end

  # Two attempts, each logged, then the member is told to try again.
  describe "draft_event says the server is unavailable when the retry fails too" do
    for {label, status} <- [
          {"fails", 503},
          {"limits the bot's rate", 429},
          {"gives up waiting for the request", 408}
        ] do
      test "when it #{label} twice", %{bypass: bypass, base_url: base_url} do
        expected_line =
          "[warning] Drafting an event for Person #{@person_id} at #{base_url} failed: "

        expected_lines = 2

        Bypass.expect(
          bypass,
          "POST",
          "/api/events",
          &respond(&1, unquote(status), ~s({"errors":{}}))
        )

        {result, log} = with_log(fn -> ServerClient.draft_event(draft_request()) end)

        assert {result, length(String.split(log, expected_line)) - 1} ==
                 {{:error, :unavailable}, expected_lines}
      end
    end

    test "when it cannot be reached", %{bypass: bypass} do
      expected_reason = :unavailable
      Bypass.down(bypass)

      {result, _log} = with_log(fn -> ServerClient.draft_event(draft_request()) end)

      assert result == {:error, expected_reason}
    end

    test "when it does not answer in time", %{bypass: bypass} do
      timeout_ms = 200
      expected_reason = :unavailable
      never_answer(bypass)

      {result, _log} = with_log(fn -> ServerClient.draft_event(draft_request(), timeout_ms) end)

      assert result == {:error, expected_reason}
    end
  end

  describe "get_event" do
    test "reads the event for the acting Person", %{bypass: bypass} do
      expected_query = %{"acting_person_id" => @person_id}
      test_process = self()

      Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", fn conn ->
        conn = Plug.Conn.fetch_query_params(conn)
        send(test_process, {:query, conn.query_params})
        respond(conn, 200, @event_body)
      end)

      result = ServerClient.get_event(@event_id, @person_id)

      assert_received {:query, ^expected_query}
      assert result == {:ok, @expected_event}
    end
  end

  # The bot posts a published event in its forum and writes its organizers
  # on the status card.
  test "get_event gives the event's Discord server, forum post and organizers", %{bypass: bypass} do
    published_body =
      @event_body
      |> JSON.decode!()
      |> Map.merge(%{
        "status" => "scheduled",
        "forum_post" => %{
          "forum_channel_id" => "1578694137836732426",
          "post_id" => "1578694137836732500"
        }
      })
      |> JSON.encode!()

    expected = {
      "1100000000000000001",
      %EventForumPost{forum_channel_id: "1578694137836732426", post_id: "1578694137836732500"},
      [
        %EventOrganizer{
          person_id: @person_id,
          display_name: "Ada",
          discord_user_id: "80351110224678912"
        }
      ]
    }

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, published_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert {event.discord_server_id, event.forum_post, event.organizers} == expected
  end

  # The status card shows how many participants are Interested.
  test "get_event gives how many participants are Interested in the event", %{bypass: bypass} do
    expected_interested_count = 3

    counted_body =
      @event_body
      |> JSON.decode!()
      |> Map.put("participation_counts", %{
        "interested" => expected_interested_count,
        "going" => 0,
        "declined" => 0
      })
      |> JSON.encode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, counted_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert event.interested_count == expected_interested_count
  end

  # The status card shows how many participants are Going, the headcount
  # while plus-ones do not exist.
  test "get_event gives how many participants are Going to the event", %{bypass: bypass} do
    expected_going_count = 2

    counted_body =
      @event_body
      |> JSON.decode!()
      |> Map.put("participation_counts", %{
        "interested" => 3,
        "going" => expected_going_count,
        "declined" => 0
      })
      |> JSON.encode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, counted_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert event.going_count == expected_going_count
  end

  # The status card shows how many participants said they are not coming:
  # those Declined.
  test "get_event gives how many participants are Declined", %{bypass: bypass} do
    expected_declined_count = 4

    counted_body =
      @event_body
      |> JSON.decode!()
      |> Map.put("participation_counts", %{
        "interested" => 3,
        "going" => 2,
        "declined" => expected_declined_count
      })
      |> JSON.encode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, counted_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert event.declined_count == expected_declined_count
  end

  # Both cards say so while the bot holds back the event's domain events.
  test "get_event gives whether the event is frozen", %{bypass: bypass} do
    frozen_body =
      @event_body
      |> JSON.decode!()
      |> Map.put("frozen", true)
      |> JSON.encode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, frozen_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert event.frozen == true
  end

  # The confirm request asks only for the domain event that set the date
  # people confirm for, and the Going and Can't make it buttons carry it.
  test "get_event gives the Event version of the domain event that set the date people confirm for",
       %{bypass: bypass} do
    expected_schedule_event_version = 5

    numbered_body =
      @event_body
      |> JSON.decode!()
      |> Map.put("schedule_event_version", expected_schedule_event_version)
      |> JSON.encode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, numbered_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert event.schedule_event_version == expected_schedule_event_version
  end

  # The personal event view shows where the event takes place.
  test "get_event gives the event's place", %{bypass: bypass} do
    expected_place = "The boathouse, north shore"

    placed_body =
      @event_body
      |> JSON.decode!()
      |> Map.put("place", expected_place)
      |> JSON.encode!()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 200, placed_body)
    )

    {:ok, event} = ServerClient.get_event(@event_id, @person_id)

    assert event.place == expected_place
  end

  # The cards mark a date tentative as the server says it is: a call for
  # interest's until one of its organizers sets the date.
  for tentative? <- [true, false] do
    test "get_event gives whether the event's date is tentative, #{tentative?}", %{bypass: bypass} do
      tentative? = unquote(tentative?)

      body =
        @event_body
        |> JSON.decode!()
        |> put_in(["schedule", "tentative"], tentative?)
        |> JSON.encode!()

      Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", &respond(&1, 200, body))

      {:ok, event} = ServerClient.get_event(@event_id, @person_id, @answer_timeout_ms)

      assert event.schedule.tentative == tentative?
    end
  end

  # The cards mark the date of a call for interest as tentative.
  for {mode, expected_mode} <- [
        {"fixed_date", :fixed_date},
        {"call_for_interest", :call_for_interest}
      ] do
    test "get_event gives the event's mode, #{mode}", %{bypass: bypass} do
      body =
        @event_body
        |> JSON.decode!()
        |> Map.put("mode", unquote(mode))
        |> JSON.encode!()

      Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", &respond(&1, 200, body))

      {:ok, event} = ServerClient.get_event(@event_id, @person_id)

      assert event.mode == unquote(expected_mode)
    end
  end

  # The bot's domain event handlers act for no Person, and see published
  # events only.
  test "get_event reads the event for a reader acting for no Person, naming none", %{
    bypass: bypass
  } do
    expected_query = %{}
    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}", fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_process, {:query, conn.query_params})
      respond(conn, 200, @event_body)
    end)

    {:ok, _event} = ServerClient.get_event(@event_id, nil)

    assert_received {:query, ^expected_query}
  end

  test "get_event logs a failed read for a reader acting for no Person as such", %{
    bypass: bypass,
    base_url: base_url
  } do
    expected_line =
      "[warning] Reading event #{@event_id} for a reader acting for no Person at #{base_url} failed: "

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/events/#{@event_id}",
      &respond(&1, 503, ~s({"errors":{}}))
    )

    {_result, log} = with_log(fn -> ServerClient.get_event(@event_id, nil) end)

    assert log =~ expected_line
  end

  describe "get_event gives a coarse reason and logs why it failed" do
    for {label, status, body, expected_reason} <- [
          {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"that it gave up waiting for the request", 408, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Reading event #{@event_id} for Person #{@person_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/events/#{@event_id}",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} = with_log(fn -> ServerClient.get_event(@event_id, @person_id) end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    test "when the server cannot be reached", %{bypass: bypass} do
      expected_reason = :unavailable
      Bypass.down(bypass)

      {result, _log} = with_log(fn -> ServerClient.get_event(@event_id, @person_id) end)

      assert result == {:error, expected_reason}
    end
  end

  describe "new_event_defaults" do
    test "reads the zone to prefill for the member in the Discord server they act in, and that it has a forum channel",
         %{
           bypass: bypass
         } do
      user_id = "80351110224678912"
      server_id = "1100000000000000001"
      expected_query = %{"discord_server_id" => server_id}
      expected_time_zone = "America/New_York"
      test_process = self()

      Bypass.expect_once(
        bypass,
        "GET",
        "/api/persons/discord/#{user_id}/new-event-defaults",
        fn conn ->
          conn = Plug.Conn.fetch_query_params(conn)
          send(test_process, {:query, conn.query_params})
          respond(conn, 200, ~s({"time_zone":"America/New_York","has_forum_channel":true}))
        end
      )

      result = ServerClient.new_event_defaults(user_id, server_id)

      assert_received {:query, ^expected_query}
      assert result == {:ok, %{time_zone: expected_time_zone, forum_channel?: true}}
    end

    # Drafting is refused there, so the bot answers that instead of
    # opening the form.
    test "reads that the Discord server has no forum channel yet", %{bypass: bypass} do
      user_id = "80351110224678912"
      server_id = "1100000000000000001"
      expected_defaults = %{time_zone: nil, forum_channel?: false}

      Bypass.expect_once(
        bypass,
        "GET",
        "/api/persons/discord/#{user_id}/new-event-defaults",
        &respond(&1, 200, ~s({"time_zone":null,"has_forum_channel":false}))
      )

      assert ServerClient.new_event_defaults(user_id, server_id) == {:ok, expected_defaults}
    end
  end

  # The form then opens with its zone empty: a prefill is no reason to keep
  # the member waiting, or to fail the click.
  test "new_event_defaults logs why it failed and returns the reason", %{
    bypass: bypass,
    base_url: base_url
  } do
    user_id = "80351110224678912"
    expected_reason = {:error_response, 403}

    expected_line =
      "[warning] Reading the new event defaults of Discord user #{user_id} at #{base_url} failed: " <>
        "it answered with status 403"

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/persons/discord/#{user_id}/new-event-defaults",
      &respond(&1, 403, ~s({"errors":{"detail":"Forbidden"}}))
    )

    {result, log} = with_log(fn -> ServerClient.new_event_defaults(user_id, nil) end)

    assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
  end

  describe "draft_again_defaults" do
    # The form of the draft's mode is prefilled from the draft, before the
    # member's Person is resolved.
    test "reads the draft's mode and what its form is prefilled with, for the member who drafts again",
         %{bypass: bypass} do
      user_id = "80351110224678912"

      expected_defaults = %{
        title: "Picnic by the lake",
        description: "Bring something to share.",
        mode: :call_for_interest,
        duration_minutes: 150,
        time_zone: "Europe/Paris"
      }

      Bypass.expect_once(
        bypass,
        "GET",
        "/api/persons/discord/#{user_id}/events/#{@event_id}/draft-again-defaults",
        &respond(
          &1,
          200,
          JSON.encode!(%{
            "title" => "Picnic by the lake",
            "description" => "Bring something to share.",
            "mode" => "call_for_interest",
            "duration_minutes" => 150,
            "time_zone" => "Europe/Paris"
          })
        )
      )

      result = ServerClient.draft_again_defaults(user_id, @event_id)

      assert result == {:ok, expected_defaults}
    end
  end

  # The button answers a draft the member may not see, or no longer a
  # draft, as a button that no longer works, and any other failure as the
  # server's.
  describe "draft_again_defaults gives a coarse reason and logs why the server did not answer" do
    for {label, status, body, expected_reason} <- [
          {"no draft the member may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"an event that is not a draft", 409,
           ~s({"errors":{"detail":"The event is not a draft.","reason":"not_a_draft"}}),
           :not_a_draft},
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected},
          {"a conflict it does not describe", 409, ~s({"errors":{"detail":"Conflict"}}),
           :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        user_id = "80351110224678912"
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Reading what drafting again from event #{@event_id} prefills for " <>
            "Discord user #{user_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/persons/discord/#{user_id}/events/#{@event_id}/draft-again-defaults",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} = with_log(fn -> ServerClient.draft_again_defaults(user_id, @event_id) end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end
  end

  defp never_answer(bypass) do
    test_pid = self()
    Bypass.pass(bypass)

    Bypass.stub(bypass, "POST", "/api/events", fn conn ->
      test_ref = Process.monitor(test_pid)

      receive do
        {:DOWN, ^test_ref, :process, ^test_pid, _reason} -> conn
      end
    end)
  end

  defp draft_request do
    %{
      person_id: @person_id,
      member: %DiscordMember{
        user_id: "80351110224678912",
        display_name: "Ada",
        server_id: "1100000000000000001",
        discord_server_admin?: false
      },
      idempotency_key: "discord-interaction:1300000000000000020",
      drafted_again_from: nil,
      draft: %{
        title: "Picnic by the lake",
        description: "Bring something to share.",
        mode: :fixed_date,
        schedule: %{
          starts_at_local: "2027-03-14T19:30",
          duration_minutes: 150,
          time_zone: "Europe/Paris"
        }
      }
    }
  end

  defp validation_body(pointer, message) do
    JSON.encode!(%{
      "errors" => %{
        "detail" => "Unprocessable Content",
        "fields" => [%{"pointer" => pointer, "message" => message}]
      }
    })
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
