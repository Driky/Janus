defmodule ServerWeb.DatePollControllerPickTest do
  use ServerWeb.ConnCase, async: true

  import Ecto.Query
  import OpenApiSpex.TestAssertions
  import ServerWeb.DatePollFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Infrastructure.DateOptionRecord

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  setup :set_forum_channel

  @operation_id "pickDate"
  @unknown_event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @unknown_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @unknown_option_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  # What a pick records, whether taken whole or not at all.
  @pick_types ["DatePollClosed", "DateChosen", "EventScheduled"]

  # Both clients pick for a Person: the web app for the Person of its
  # session, the bot for the Person its interaction resolved. Nobody voted:
  # the organizers decide.
  for {label, client} <- [{"the web app", :web}, {"the bot", :bot}] do
    test "POST /api/events/:event_id/date-poll/pick schedules an organizer's event for #{label} with the date option picked, its date no longer tentative, closing the poll",
         %{conn: conn, discord_server_id: discord_server_id} do
      %{event_id: event_id, organizer_id: organizer_id, options: [_saturday, sunday]} =
        picking!(conn, discord_server_id)

      expected_schedule = %{
        "starts_at" => "2099-06-14T16:00:00Z",
        "ends_at" => "2099-06-14T19:00:00Z",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180,
        "tentative" => false
      }

      expected_poll = {"closed", "pick", sunday}

      picked =
        conn
        |> put_api_token(unquote(client))
        |> pick(event_id, organizer_id, sunday)

      body = json_response(picked, 200)
      poll = read(conn, event_id)

      assert {body["event_id"], body["status"], body["schedule"],
              {poll["status"], poll["closed_reason"], poll["chosen_option_id"]}, recorded_types()} ==
               {event_id, "scheduled", expected_schedule, expected_poll, @pick_types}

      assert_operation_response(picked, @operation_id)
    end
  end

  # Every reader sees a published event, but only its organizers pick its
  # date, as only they set it.
  test "POST /api/events/:event_id/date-poll/pick answers the 403 the API spec describes to a Person who does not organize the event, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: [saturday, _sunday]} = picking!(conn, discord_server_id)
    expected_body = %{"errors" => %{"detail" => "Only the event's organizers may pick its date."}}

    refused = pick(conn, event_id, register_person!(), saturday)

    assert {json_response(refused, 403), recorded_types()} == {expected_body, []}
    assert_operation_response(refused, @operation_id)
  end

  # A draft is private to its organizers; telling it apart from a missing
  # event would reveal it.
  for {label, arrange} <- [
        {"no event has", :missing},
        {"names a draft the Person does not organize", :draft}
      ] do
    test "POST /api/events/:event_id/date-poll/pick answers the 404 the API spec describes to an ID that #{label}",
         %{conn: conn, discord_server_id: discord_server_id} do
      event_id = event_id(unquote(arrange), conn, discord_server_id)
      expected_body = %{"errors" => %{"detail" => "Not Found"}}

      refused = pick(conn, event_id, register_person!(), @unknown_option_id)

      assert json_response(refused, 404) == expected_body
      assert_operation_response(refused, @operation_id)
    end
  end

  for {label, reason, detail} <- [
        {"a draft", "not_published", "The event is a draft: it has no date poll to pick from."},
        {"an event gauging interest with no poll", "no_poll",
         "No date poll was ever opened on the event: its date is set directly."},
        {"a scheduled event", "already_scheduled",
         "The event is scheduled already: its date is fixed."},
        {"an event that took place", "already_took_place",
         "The event already took place: its date can no longer be picked."},
        {"a cancelled event", "already_cancelled",
         "The event is cancelled: its date can no longer be picked."},
        {"a date option whose start has passed", "option_passed",
         "The start of the date option picked has passed."}
      ] do
    test "POST /api/events/:event_id/date-poll/pick answers an organizer the 409 the API spec describes for #{label}, recording nothing",
         %{conn: conn, discord_server_id: discord_server_id} do
      {event_id, organizer_id, option_id} = arrange!(unquote(reason), conn, discord_server_id)
      recorded_before = recorded_types()
      expected_body = %{"errors" => %{"detail" => unquote(detail), "reason" => unquote(reason)}}

      refused = pick(conn, event_id, organizer_id, option_id)

      assert {json_response(refused, 409), recorded_types()} == {expected_body, recorded_before}
      assert_operation_response(refused, @operation_id)
    end
  end

  # A dropdown drawn for a poll that closed, used once another was opened:
  # the new poll stays open, and the event picks a date.
  test "POST /api/events/:event_id/date-poll/pick answers the 422 the API spec describes, naming /option_id, to a date option of a poll replaced since, recording nothing",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, organizer_id: organizer_id, poll_id: poll_id, options: [saturday, _]} =
      picking!(conn, discord_server_id)

    conn
    |> post_json(~p"/api/events/#{event_id}/date-poll/close", %{
      "acting_person_id" => organizer_id,
      "date_poll_id" => poll_id
    })
    |> json_response(200)

    open!(conn, event_id, organizer_id)
    recorded_before = recorded_types()

    refused = pick(conn, event_id, organizer_id, saturday)

    assert {pointers(refused), read(conn, event_id)["status"], recorded_types()} ==
             {["/option_id"], "open", recorded_before}

    assert_operation_response(refused, @operation_id)
  end

  test "POST /api/events/:event_id/date-poll/pick answers the 422 the API spec describes, naming /acting_person_id, to an acting Person ID no Person has",
       %{conn: conn, discord_server_id: discord_server_id} do
    %{event_id: event_id, options: [saturday, _sunday]} = picking!(conn, discord_server_id)

    refused = pick(conn, event_id, @unknown_person_id, saturday)

    assert pointers(refused) == ["/acting_person_id"]
    assert_operation_response(refused, @operation_id)
  end

  defp pick(conn, event_id, acting_person_id, option_id),
    do:
      post_json(conn, ~p"/api/events/#{event_id}/date-poll/pick", %{
        "acting_person_id" => acting_person_id,
        "option_id" => option_id
      })

  defp pointers(refused),
    do: for(field <- json_response(refused, 422)["errors"]["fields"], do: field["pointer"])

  defp read(conn, event_id),
    do: conn |> get(~p"/api/events/#{event_id}/date-poll") |> json_response(200)

  defp event_id(:missing, _conn, _discord_server_id), do: @unknown_event_id
  defp event_id(:draft, conn, discord_server_id), do: draft!(conn, discord_server_id)["event_id"]

  # An event the conflict `reason` refuses a pick on, its organizer, and the
  # date option to pick.
  defp arrange!("not_published", conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id)
    {drafted["event_id"], hd(drafted["organizer_ids"]), @unknown_option_id}
  end

  defp arrange!("no_poll", conn, discord_server_id) do
    published = publish_call_for_interest!(conn, discord_server_id)
    {published["event_id"], hd(published["organizer_ids"]), @unknown_option_id}
  end

  # The scheduled event picked already by a first click, the option of the
  # second being another one.
  defp arrange!("already_scheduled", conn, discord_server_id) do
    %{event_id: event_id, organizer_id: organizer_id, options: [saturday, sunday]} =
      picking!(conn, discord_server_id)

    conn |> pick(event_id, organizer_id, saturday) |> json_response(200)
    {event_id, organizer_id, sunday}
  end

  defp arrange!("already_took_place", conn, discord_server_id) do
    {event_id, _organizer_id, _option_id} =
      arranged = arrange!("already_scheduled", conn, discord_server_id)

    {1, nil} =
      Server.Repo.update_all(
        from(event in Server.EventPlanning.Infrastructure.EventRecord,
          where: event.id == ^event_id
        ),
        set: [status: :took_place, took_place_at: ~U[2099-06-14 00:00:00.000000Z]]
      )

    arranged
  end

  defp arrange!("already_cancelled", conn, discord_server_id) do
    %{event_id: event_id, organizer_id: organizer_id, options: [saturday, _sunday]} =
      picking!(conn, discord_server_id)

    conn
    |> post_json(~p"/api/events/#{event_id}/cancel", %{"acting_person_id" => organizer_id})
    |> json_response(200)

    {event_id, organizer_id, saturday}
  end

  # The API opens no poll on a start that has passed, so time is moved on
  # in the store: Saturday was in 2020.
  defp arrange!("option_passed", conn, discord_server_id) do
    %{event_id: event_id, organizer_id: organizer_id, options: [saturday, _sunday]} =
      picking!(conn, discord_server_id)

    {1, nil} =
      Server.Repo.update_all(from(option in DateOptionRecord, where: option.id == ^saturday),
        set: [starts_at: ~U[2020-06-13 16:00:00Z]]
      )

    {event_id, organizer_id, saturday}
  end

  # The types of what picks record, as the outbox holds them.
  defp recorded_types do
    Server.Repo.all(
      from row in OutboxRow,
        where: row.type in @pick_types,
        order_by: [row.transaction_id, row.sequence],
        select: row.type
    )
  end
end
