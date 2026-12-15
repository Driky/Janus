defmodule ServerWeb.DatePollControllerVoteTest do
  use ServerWeb.ConnCase, async: true

  import Ecto.Query
  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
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

  @operation_id "voteOnDatePoll"
  @unknown_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @other_option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a09"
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

  # Both clients vote for a Person: the web app for the Person of its
  # session, the bot for the Person its interaction resolved.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "PUT /api/events/:event_id/date-poll/ballot takes the first ballot of a participant on the roster for #{label}, recording AvailabilitySubmitted, and answers the poll with it",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
      voter = interested!(conn, event_id)

      expected_ballot = %{
        "person_id" => voter,
        "counted" => true,
        "answers" => [
          %{"option_id" => saturday, "answer" => "yes"},
          %{"option_id" => sunday, "answer" => "no"}
        ]
      }

      expected_recorded = [
        %{"event_id" => event_id, "date_poll_id" => poll_id(conn, event_id), "person_id" => voter}
      ]

      voted =
        conn
        |> put_api_token(unquote(client))
        |> put_json(
          ~p"/api/events/#{event_id}/date-poll/ballot",
          vote_request(voter, [{sunday, "no"}, {saturday, "yes"}])
        )

      body = json_response(voted, 200)

      assert {tally(body), body["leader"], body["ballots"], body["own_ballot"],
              recorded("AvailabilitySubmitted")} ==
               {[{1, 0}, {0, 0}], %{"kind" => "clear_leader", "option_id" => saturday},
                [expected_ballot], expected_ballot, expected_recorded}

      assert_operation_response(voted, @operation_id)
    end
  end

  # The dropdown submitted with nothing selected: no to every option, and
  # the Person has voted all the same.
  test "PUT /api/events/:event_id/date-poll/ballot takes a ballot of no to every date option, with nothing leading",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
    voter = interested!(conn, event_id)

    body =
      conn
      |> put_json(
        ~p"/api/events/#{event_id}/date-poll/ballot",
        vote_request(voter, [{saturday, "no"}, {sunday, "no"}])
      )
      |> json_response(200)

    assert {tally(body), body["leader"], length(body["ballots"]),
            length(recorded("AvailabilitySubmitted"))} ==
             {[{0, 0}, {0, 0}], %{"kind" => "none"}, 1, 1}
  end

  # One ballot per Person, replaced whole: a different one records
  # AvailabilityChanged, the same one again nothing.
  test "PUT /api/events/:event_id/date-poll/ballot replaces a ballot whole, recording AvailabilityChanged, and records nothing for the same answers again",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
    voter = interested!(conn, event_id)
    path = ~p"/api/events/#{event_id}/date-poll/ballot"

    conn
    |> put_json(path, vote_request(voter, [{saturday, "yes"}, {sunday, "no"}]))
    |> json_response(200)

    changed =
      conn
      |> put_json(path, vote_request(voter, [{saturday, "no"}, {sunday, "if_needed"}]))
      |> json_response(200)

    again =
      conn
      |> put_json(path, vote_request(voter, [{sunday, "if_needed"}, {saturday, "no"}]))
      |> json_response(200)

    assert {tally(changed), changed["leader"], length(changed["ballots"]), again,
            length(recorded("AvailabilitySubmitted")), length(recorded("AvailabilityChanged"))} ==
             {[{0, 0}, {0, 1}], %{"kind" => "clear_leader", "option_id" => sunday}, 1, changed, 1,
              1}
  end

  # Available first, then yes; options equal on both are a tie.
  test "GET /api/events/:event_id/date-poll answers the tally of every counted ballot, available first, then yes, and a tie",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
    [first, second, third] = for _voter <- 1..3, do: interested!(conn, event_id)
    path = ~p"/api/events/#{event_id}/date-poll/ballot"

    vote!(conn, path, first, [{saturday, "yes"}, {sunday, "yes"}])
    vote!(conn, path, second, [{saturday, "yes"}, {sunday, "if_needed"}])
    leading = read(conn, event_id, nil)
    vote!(conn, path, third, [{saturday, "no"}, {sunday, "if_needed"}])
    available_first = read(conn, event_id, nil)

    assert {tally(leading), leading["leader"], tally(available_first), available_first["leader"],
            Enum.map(available_first["ballots"], & &1["person_id"])} ==
             {[{2, 0}, {1, 1}], %{"kind" => "clear_leader", "option_id" => saturday},
              [{2, 0}, {1, 2}], %{"kind" => "clear_leader", "option_id" => sunday},
              [first, second, third]}
  end

  test "GET /api/events/:event_id/date-poll answers a tie of options equal on both counts",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
    [first, second] = for _voter <- 1..2, do: interested!(conn, event_id)
    path = ~p"/api/events/#{event_id}/date-poll/ballot"

    vote!(conn, path, first, [{saturday, "yes"}, {sunday, "no"}])
    vote!(conn, path, second, [{saturday, "no"}, {sunday, "yes"}])

    assert read(conn, event_id, nil)["leader"] == %{
             "kind" => "tie",
             "option_ids" => [saturday, sunday]
           }
  end

  # The tally counts the roster's ballots: one who declines or withdraws
  # keeps their ballot, uncounted, until they come back.
  for {label, leave} <- [{"declines", "decline-participation"}, {"withdraws", "withdraw"}] do
    test "GET /api/events/:event_id/date-poll keeps the ballot of a voter who then #{label}, uncounted, and counts it again once they click Interested",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
      voter = interested!(conn, event_id)

      vote!(conn, ~p"/api/events/#{event_id}/date-poll/ballot", voter, [
        {saturday, "yes"},
        {sunday, "no"}
      ])

      conn
      |> post_json("/api/events/#{event_id}/#{unquote(leave)}", %{"acting_person_id" => voter})
      |> json_response(200)

      off = read(conn, event_id, voter)
      interested!(conn, event_id, voter)
      back = read(conn, event_id, voter)

      assert {tally(off), off["leader"], Enum.map(off["ballots"], & &1["counted"]),
              off["own_ballot"]["counted"], tally(back), back["own_ballot"]["counted"]} ==
               {[{0, 0}, {0, 0}], %{"kind" => "none"}, [false], false, [{1, 0}, {0, 0}], true}
    end
  end

  # Refused in this order, recording nothing, each case answering the
  # first reason that holds.
  for reason <- ["not_published", "no_longer_open", "no_poll", "poll_closed", "not_on_roster"] do
    test "PUT /api/events/:event_id/date-poll/ballot answers the 409 the API spec describes, reason #{reason}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, voter: voter, options: options} =
        arrange!(unquote(reason), conn, discord_server_id)

      conn =
        put_json(
          conn,
          ~p"/api/events/#{event_id}/date-poll/ballot",
          vote_request(voter, Enum.map(options, &{&1, "yes"}))
        )

      assert {json_response(conn, 409)["errors"]["reason"], recorded_votes()} ==
               {unquote(reason), 0}

      assert_operation_response(conn, @operation_id)
    end
  end

  for {label, arrange} <- [
        {"no event has", :missing},
        {"names a draft the Person does not organize", :draft}
      ] do
    test "PUT /api/events/:event_id/date-poll/ballot answers the 404 the API spec describes to an ID that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      event_id = event_id(unquote(arrange), conn, discord_server_id)

      conn =
        put_json(
          conn,
          ~p"/api/events/#{event_id}/date-poll/ballot",
          vote_request(register_person!(), [{@other_option_id, "yes"}, {@other_option_id, "no"}])
        )

      assert json_response(conn, 404)
      assert_operation_response(conn, @operation_id)
    end
  end

  # Anyone off the roster is refused, an organizer included: the reply
  # tells them to click Interested first.
  for {label, arrange} <- [
        {"a Declined participant", :declined},
        {"a Withdrawn participant", :withdrawn},
        {"an organizer with no participation", :organizer}
      ] do
    test "PUT /api/events/:event_id/date-poll/ballot refuses #{label} as not on the roster",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, organizer_id: organizer_id, options: options} =
        picking!(conn, discord_server_id)

      voter = off_roster!(unquote(arrange), conn, event_id, organizer_id)

      conn =
        put_json(
          conn,
          ~p"/api/events/#{event_id}/date-poll/ballot",
          vote_request(voter, Enum.map(options, &{&1, "yes"}))
        )

      assert {json_response(conn, 409)["errors"]["reason"], recorded_votes()} ==
               {"not_on_roster", 0}
    end
  end

  # A change refused leaves the ballot cast before whole: counted as it
  # was once the poll closed, uncounted for a voter off the roster.
  for {label, overtake, reason, counted, tally} <- [
        {"the poll closed", :poll_closed, "poll_closed", true, [{1, 0}, {0, 0}]},
        {"the voter declined", :declined, "not_on_roster", false, [{0, 0}, {0, 0}]},
        {"the voter withdrew", :withdrawn, "not_on_roster", false, [{0, 0}, {0, 0}]}
      ] do
    test "PUT /api/events/:event_id/date-poll/ballot refuses a change of ballot once #{label}, keeping the ballot cast before",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, options: [saturday, sunday]} = picking!(conn, discord_server_id)
      voter = interested!(conn, event_id)
      path = ~p"/api/events/#{event_id}/date-poll/ballot"

      expected_ballot = %{
        "person_id" => voter,
        "counted" => unquote(counted),
        "answers" => [
          %{"option_id" => saturday, "answer" => "yes"},
          %{"option_id" => sunday, "answer" => "no"}
        ]
      }

      vote!(conn, path, voter, [{saturday, "yes"}, {sunday, "no"}])
      overtake!(unquote(overtake), conn, event_id, voter)

      refused =
        conn
        |> put_json(path, vote_request(voter, [{saturday, "no"}, {sunday, "yes"}]))
        |> json_response(409)

      kept = read(conn, event_id, voter)

      assert {refused["errors"]["reason"], kept["own_ballot"], tally(kept),
              recorded("AvailabilityChanged")} ==
               {unquote(reason), expected_ballot, unquote(tally), []}
    end
  end

  # A dropdown drawn for a poll replaced since sends the options of that
  # poll: the ballot is checked against the current poll, once every
  # conflict is ruled out.
  for {label, answers, pointer} <- [
        {"a date option that is not the current poll's", [{0, "yes"}, {:other, "no"}],
         "/answers/1/option_id"},
        {"a date option answered twice", [{0, "yes"}, {0, "no"}], "/answers/1/option_id"}
      ] do
    test "PUT /api/events/:event_id/date-poll/ballot answers the 422 the API spec describes, naming #{pointer}, to #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, options: options} = picking!(conn, discord_server_id)
      voter = interested!(conn, event_id)
      expected_pointers = [unquote(pointer)]

      answers =
        for {option, answer} <- unquote(Macro.escape(answers)) do
          {if(option == :other, do: @other_option_id, else: Enum.at(options, option)), answer}
        end

      conn =
        put_json(conn, ~p"/api/events/#{event_id}/date-poll/ballot", vote_request(voter, answers))

      assert {pointers(json_response(conn, 422)), recorded_votes()} == {expected_pointers, 0}
      assert_operation_response(conn, @operation_id)
    end
  end

  # Every date option of the poll is answered: a poll of three takes no
  # ballot of two.
  test "PUT /api/events/:event_id/date-poll/ballot answers the 422 the API spec describes, naming /answers, to a ballot that leaves out a date option of the poll, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    monday = %{"starts_at_local" => "2099-06-15T18:00"}

    %{event_id: event_id, options: [saturday, sunday, _monday]} =
      picking!(conn, discord_server_id, Map.update!(@poll, "options", &(&1 ++ [monday])))

    voter = interested!(conn, event_id)

    conn =
      put_json(
        conn,
        ~p"/api/events/#{event_id}/date-poll/ballot",
        vote_request(voter, [{saturday, "yes"}, {sunday, "no"}])
      )

    assert {pointers(json_response(conn, 422)), recorded_votes()} == {["/answers"], 0}
    assert_operation_response(conn, @operation_id)
  end

  test "PUT /api/events/:event_id/date-poll/ballot answers the 422 the API spec describes, naming /acting_person_id, to an acting Person ID no Person has",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: options} = picking!(conn, discord_server_id)

    conn =
      put_json(
        conn,
        ~p"/api/events/#{event_id}/date-poll/ballot",
        vote_request(@unknown_person_id, Enum.map(options, &{&1, "yes"}))
      )

    assert pointers(json_response(conn, 422)) == ["/acting_person_id"]
    assert_operation_response(conn, @operation_id)
  end

  # Each date option's counts, in the poll's order: {yes, if needed}.
  defp tally(body), do: Enum.map(body["options"], &{&1["yes_count"], &1["if_needed_count"]})

  defp read(conn, event_id, reader) do
    query = if reader, do: %{"acting_person_id" => reader}, else: %{}
    conn |> get(~p"/api/events/#{event_id}/date-poll", query) |> json_response(200)
  end

  defp poll_id(conn, event_id), do: read(conn, event_id, nil)["id"]

  defp vote!(conn, path, voter, answers),
    do: conn |> put_json(path, vote_request(voter, answers)) |> json_response(200)

  defp vote_request(acting_person_id, answers) do
    %{
      "acting_person_id" => acting_person_id,
      "answers" =>
        for({option_id, answer} <- answers, do: %{"option_id" => option_id, "answer" => answer})
    }
  end

  defp pointers(%{"errors" => %{"fields" => fields}}), do: Enum.map(fields, & &1["pointer"])

  # The payloads of the domain events of `type` the outbox holds.
  defp recorded(type) do
    Server.Repo.all(
      from row in OutboxRow,
        where: row.type == ^type,
        order_by: [row.transaction_id, row.sequence],
        select: row.payload
    )
  end

  defp recorded_votes,
    do:
      Server.Repo.aggregate(
        from(row in OutboxRow,
          where: row.type in ["AvailabilitySubmitted", "AvailabilityChanged"]
        ),
        :count
      )

  # An event the conflict `reason` refuses a vote on, a Person who would
  # vote on it, and the date options they would answer.
  defp arrange!("not_published", conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id)

    %{
      event_id: drafted["event_id"],
      voter: hd(drafted["organizer_ids"]),
      options: [@other_option_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a0a"]
    }
  end

  defp arrange!("no_longer_open", conn, discord_server_id) do
    %{event_id: event_id, organizer_id: organizer_id, options: options} =
      picking!(conn, discord_server_id)

    voter = interested!(conn, event_id)

    conn
    |> post_json(~p"/api/events/#{event_id}/cancel", %{"acting_person_id" => organizer_id})
    |> json_response(200)

    %{event_id: event_id, voter: voter, options: options}
  end

  defp arrange!("no_poll", conn, discord_server_id) do
    event_id = publish_call_for_interest!(conn, discord_server_id)["event_id"]
    voter = interested!(conn, event_id)

    %{
      event_id: event_id,
      voter: voter,
      options: [@other_option_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a0a"]
    }
  end

  # The scheduler closed the poll, its deadline having passed.
  defp arrange!("poll_closed", conn, discord_server_id) do
    %{event_id: event_id, options: options} = picking!(conn, discord_server_id)
    voter = interested!(conn, event_id)
    close_at_deadline!()

    %{event_id: event_id, voter: voter, options: options}
  end

  defp arrange!("not_on_roster", conn, discord_server_id) do
    %{event_id: event_id, options: options} = picking!(conn, discord_server_id)
    %{event_id: event_id, voter: register_person!(), options: options}
  end

  defp event_id(:missing, _conn, _discord_server_id), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:draft, conn, discord_server_id), do: draft!(conn, discord_server_id)["event_id"]

  defp off_roster!(:organizer, _conn, _event_id, organizer_id), do: organizer_id

  defp off_roster!(:declined, conn, event_id, _organizer_id) do
    voter = register_person!()
    decline!(conn, event_id, voter)
    voter
  end

  defp off_roster!(:withdrawn, conn, event_id, _organizer_id) do
    voter = interested!(conn, event_id)
    withdraw!(conn, event_id, voter)
    voter
  end

  # What happened since the voter cast their ballot.
  defp overtake!(:poll_closed, _conn, _event_id, _voter), do: close_at_deadline!()
  defp overtake!(:declined, conn, event_id, voter), do: decline!(conn, event_id, voter)
  defp overtake!(:withdrawn, conn, event_id, voter), do: withdraw!(conn, event_id, voter)

  defp close_at_deadline!,
    do: %{closed: 1} = PollDeadlineScheduler.close(now: ~U[2099-06-10 16:00:01Z], batch_size: 100)

  defp decline!(conn, event_id, person_id) do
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

  # A Person who clicked Interested on the event: a new one by default.
  defp interested!(conn, event_id, person_id \\ register_person!()) do
    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => person_id})
    |> json_response(200)

    person_id
  end

  # A published call for interest with a poll open on it: the event, its
  # organizer and the IDs of its two date options, Saturday then Sunday.
  defp picking!(conn, discord_server_id, poll \\ @poll) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    event_id = published["event_id"]

    opened =
      conn
      |> post_json(
        ~p"/api/events/#{event_id}/date-polls",
        Map.put(poll, "acting_person_id", organizer_id)
      )
      |> json_response(201)

    %{
      event_id: event_id,
      organizer_id: organizer_id,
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

  defp register_person!(discord_user_id \\ unique_snowflake()) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
