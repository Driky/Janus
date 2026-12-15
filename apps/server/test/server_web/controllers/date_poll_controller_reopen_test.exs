defmodule ServerWeb.DatePollControllerReopenTest do
  use ServerWeb.ConnCase, async: true

  import Ecto.Query
  import ExUnit.CaptureLog
  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Infrastructure.BallotAnswerRecord
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.PollDeadlineScheduler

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
  # The poll opened next, a week later.
  @next_poll %{
    @poll
    | "options" => [
        %{"starts_at_local" => "2099-06-20T18:00"},
        %{"starts_at_local" => "2099-06-21T18:00"}
      ],
      "deadline_at_local" => "2099-06-17T18:00"
  }

  # However the poll closed with no date chosen, its organizers change the
  # dates or the deadline by opening another one.
  for {label, close} <- [{"its deadline", :deadline}, {"an organizer", :organizer}] do
    test "POST /api/events/:event_id/date-polls opens another poll once #{label} closed the current one, the event still picking a date",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, organizer_id: organizer_id, poll: replaced} =
        picking = picking!(conn, discord_server_id)

      close!(unquote(close), conn, picking)

      opened =
        post_json(
          conn,
          ~p"/api/events/#{event_id}/date-polls",
          Map.put(@next_poll, "acting_person_id", organizer_id)
        )

      poll = json_response(opened, 201)

      expected_recorded =
        for id <- [replaced["id"], poll["id"]],
            do: %{"event_id" => event_id, "date_poll_id" => id, "person_id" => organizer_id}

      event = conn |> get(~p"/api/events/#{event_id}") |> json_response(200)

      assert {poll["id"] == replaced["id"], poll["status"], starts(poll), read(conn, event_id),
              event["status"], event["schedule"], recorded("DatePollOpened")} ==
               {false, "open", ["2099-06-20T16:00:00Z", "2099-06-21T16:00:00Z"], poll,
                "picking_a_date", nil, expected_recorded}

      assert_operation_response(opened, "openDatePoll")
    end
  end

  # The old answers are to dates nobody votes on any more: they stay
  # stored and count in no tally.
  test "GET /api/events/:event_id/date-poll answers the new poll with a tally of 0 and no ballot, the ballots of the replaced one kept",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, poll: replaced} = picking = picking!(conn, discord_server_id)
    voter = interested!(conn, event_id)
    [saturday, sunday] = option_ids(replaced)
    vote!(conn, event_id, voter, [{saturday, "yes"}, {sunday, "no"}])

    reopen!(conn, picking)
    current = read(conn, event_id, voter)

    assert {tally(current), current["leader"], current["ballots"], current["own_ballot"],
            stored_answers(replaced["id"])} ==
             {[{0, 0}, {0, 0}], %{"kind" => "none"}, [], nil,
              Enum.sort([{voter, saturday, :yes}, {voter, sunday, :no}])}
  end

  # A Person's first ballot is told apart poll by poll: they submitted
  # their availability for these dates once, never changed it.
  test "PUT /api/events/:event_id/date-poll/ballot records AvailabilitySubmitted for the first vote in the new poll of a voter of the replaced one",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, poll: replaced} = picking = picking!(conn, discord_server_id)
    voter = interested!(conn, event_id)
    vote!(conn, event_id, voter, Enum.map(option_ids(replaced), &{&1, "yes"}))

    poll = reopen!(conn, picking)
    [saturday, sunday] = option_ids(poll)

    voted =
      conn
      |> vote(event_id, voter, [{saturday, "no"}, {sunday, "yes"}])
      |> json_response(200)

    expected_submitted =
      for id <- [replaced["id"], poll["id"]],
          do: %{"event_id" => event_id, "date_poll_id" => id, "person_id" => voter}

    assert {tally(voted), recorded("AvailabilitySubmitted"), recorded("AvailabilityChanged")} ==
             {[{0, 0}, {1, 0}], expected_submitted, []}
  end

  # The dropdown of a Dates tab drawn before the new poll holds the options
  # of the replaced one, even those with the start of a current option.
  test "PUT /api/events/:event_id/date-poll/ballot answers the 422 the API spec describes, naming the date options, to a vote from a dropdown drawn for the replaced poll, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, poll: replaced} = picking = picking!(conn, discord_server_id)
    voter = interested!(conn, event_id)
    reopen!(conn, picking, @poll)

    refused = vote(conn, event_id, voter, Enum.map(option_ids(replaced), &{&1, "yes"}))

    %{"errors" => %{"fields" => [%{"pointer" => pointer} | _]}} = json_response(refused, 422)

    assert {pointer, read(conn, event_id, voter)["ballots"], recorded("AvailabilitySubmitted")} ==
             {"/answers/0/option_id", [], []}

    assert_operation_response(refused, "voteOnDatePoll")
  end

  # One poll open at most, the second as the first.
  test "POST /api/events/:event_id/date-polls answers the 409 the API spec describes while the new poll is open, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, organizer_id: organizer_id} =
      picking = picking!(conn, discord_server_id)

    poll = reopen!(conn, picking)
    recorded_before = recorded("DatePollOpened")

    refused =
      post_json(
        conn,
        ~p"/api/events/#{event_id}/date-polls",
        Map.put(@next_poll, "acting_person_id", organizer_id)
      )

    assert {json_response(refused, 409)["errors"]["reason"], read(conn, event_id),
            recorded("DatePollOpened")} == {"poll_already_open", poll, recorded_before}

    assert_operation_response(refused, "openDatePoll")
  end

  # The current poll is the one with the last ID, and IDs carry the instant
  # they were made: while the server's clock is behind the one that made
  # the last poll's, no poll it opens could be the current one.
  test "POST /api/events/:event_id/date-polls answers the 503 the API spec describes while the last poll's ID is ahead of the server's clock, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, organizer_id: organizer_id} =
      picking = picking!(conn, discord_server_id)

    close!(:organizer, conn, picking)
    put_ahead_of_the_clock!(picking.poll)
    recorded_before = recorded("DatePollOpened")

    {refused, log} =
      with_log(fn ->
        post_json(
          conn,
          ~p"/api/events/#{event_id}/date-polls",
          Map.put(@next_poll, "acting_person_id", organizer_id)
        )
      end)

    assert {Map.keys(json_response(refused, 503)["errors"]), recorded("DatePollOpened"),
            log =~ event_id} == {["detail"], recorded_before, true}

    assert_operation_response(refused, "openDatePoll")
  end

  # Stores `poll`, closed, again under an ID no clock has reached.
  defp put_ahead_of_the_clock!(poll) do
    record = Server.Repo.get!(DatePollRecord, poll["id"])
    "01" <> rest = record.id
    Server.Repo.insert!(%{record | id: "ff" <> rest})
  end

  # Closes the event's poll, then opens `poll` in its place.
  defp reopen!(conn, picking, poll \\ @next_poll) do
    close!(:organizer, conn, picking)
    open!(conn, picking.event_id, picking.organizer_id, poll)
  end

  defp close!(:deadline, _conn, _picking),
    do: %{closed: 1} = PollDeadlineScheduler.close(now: ~U[2099-06-10 16:00:01Z], batch_size: 100)

  defp close!(:organizer, conn, %{event_id: event_id, organizer_id: organizer_id, poll: poll}) do
    conn
    |> post_json(~p"/api/events/#{event_id}/date-poll/close", %{
      "acting_person_id" => organizer_id,
      "date_poll_id" => poll["id"]
    })
    |> json_response(200)
  end

  defp open!(conn, event_id, organizer_id, poll) do
    conn
    |> post_json(
      ~p"/api/events/#{event_id}/date-polls",
      Map.put(poll, "acting_person_id", organizer_id)
    )
    |> json_response(201)
  end

  defp option_ids(poll), do: Enum.map(poll["options"], & &1["id"])
  defp starts(poll), do: Enum.map(poll["options"], & &1["starts_at"])

  # Each date option's counts, in the poll's order: {yes, if needed}.
  defp tally(poll), do: Enum.map(poll["options"], &{&1["yes_count"], &1["if_needed_count"]})

  defp read(conn, event_id, reader \\ nil) do
    query = if reader, do: %{"acting_person_id" => reader}, else: %{}
    conn |> get(~p"/api/events/#{event_id}/date-poll", query) |> json_response(200)
  end

  defp vote(conn, event_id, voter, answers) do
    put_json(conn, ~p"/api/events/#{event_id}/date-poll/ballot", %{
      "acting_person_id" => voter,
      "answers" =>
        for({option_id, answer} <- answers, do: %{"option_id" => option_id, "answer" => answer})
    })
  end

  defp vote!(conn, event_id, voter, answers),
    do: conn |> vote(event_id, voter, answers) |> json_response(200)

  # The answers stored for the poll `date_poll_id`, whichever poll the API
  # answers.
  defp stored_answers(date_poll_id) do
    Server.Repo.all(
      from answer in BallotAnswerRecord,
        where: answer.date_poll_id == ^date_poll_id,
        order_by: [answer.person_id, answer.option_id],
        select: {answer.person_id, answer.option_id, answer.answer}
    )
  end

  # The payloads of the domain events of `type` the outbox holds.
  defp recorded(type) do
    Server.Repo.all(
      from row in OutboxRow,
        where: row.type == ^type,
        order_by: [row.transaction_id, row.sequence],
        select: row.payload
    )
  end

  # A new Person who clicked Interested on the event.
  defp interested!(conn, event_id) do
    person_id = register_person!()

    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => person_id})
    |> json_response(200)

    person_id
  end

  # A published call for interest with a poll open on it.
  defp picking!(conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    event_id = published["event_id"]

    %{
      event_id: event_id,
      organizer_id: organizer_id,
      poll: open!(conn, event_id, organizer_id, @poll)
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

  defp register_person! do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: unique_snowflake(),
        display_name: "Ada"
      })

    person.id.value
  end
end
