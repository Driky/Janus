defmodule ServerWeb.DraftAgainDefaultsControllerTest do
  use ServerWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions
  import Server.SnowflakeFixture

  alias Server.EventPlanning.ForumChannelsStubs

  # The member who asks, fresh, so no other test writes their Discord
  # account.
  setup %{conn: conn},
    do: {:ok, conn: put_api_token(conn, :bot), discord_user_id: unique_snowflake()}

  @operation_id "getDraftAgainDefaults"

  # The bot prefills the New event form with it, before the member's
  # Person is resolved, when an organizer drafts again from a draft whose
  # start has passed. The start is left for them to type.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers the draft's title, description, duration and zone to its organizer",
       %{conn: conn, discord_user_id: discord_user_id} do
    organizer_id = register_person!(discord_user_id)
    draft = draft!(organizer_id)

    expected_body = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "fixed_date",
      "duration_minutes" => 150,
      "time_zone" => "Asia/Tokyo"
    }

    conn = get(conn, defaults_path(discord_user_id, draft.id.value))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # The draft the bot offers Draft again for: drafted while its start was
  # ahead, read once it has passed.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers the prefill of a draft whose start has passed to its organizer",
       %{conn: conn, discord_user_id: discord_user_id} do
    organizer_id = register_person!(discord_user_id)
    drafted_at = ~U[2020-01-01 00:00:00Z]
    past_start_local = "2021-06-12T18:00"
    draft = draft!(organizer_id, past_start_local, drafted_at)

    expected_body = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "fixed_date",
      "duration_minutes" => 150,
      "time_zone" => "Asia/Tokyo"
    }

    conn = get(conn, defaults_path(discord_user_id, draft.id.value))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A call for interest whose tentative start has passed is drafted again
  # as a call for interest: the bot opens the form of the draft's mode.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers the mode of a call for interest whose tentative start has passed, with its duration and zone",
       %{conn: conn, discord_user_id: discord_user_id} do
    organizer_id = register_person!(discord_user_id)
    drafted_at = ~U[2020-01-01 00:00:00Z]
    past_start_local = "2021-06-12T18:00"
    draft = draft!(organizer_id, past_start_local, drafted_at, "call_for_interest")

    expected_body = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "call_for_interest",
      "duration_minutes" => 150,
      "time_zone" => "Asia/Tokyo"
    }

    conn = get(conn, defaults_path(discord_user_id, draft.id.value))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # A call for interest is a draft with no start yet, never offered Draft
  # again on its setup card: should a stale or forged click read it, it has
  # no duration or zone to prefill.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers no duration or zone for a draft with no start yet",
       %{conn: conn, discord_user_id: discord_user_id} do
    organizer_id = register_person!(discord_user_id)
    call_for_interest = draft!(organizer_id, nil)

    expected_body = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "call_for_interest",
      "duration_minutes" => nil,
      "time_zone" => nil
    }

    conn = get(conn, defaults_path(discord_user_id, call_for_interest.id.value))

    assert json_response(conn, 200) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  # Only a draft's organizers draft again from it, and telling a hidden
  # draft apart from a missing event would reveal it.
  for {label, scenario} <- [
        {"no Person is linked to the Discord account", :unknown_member},
        {"no event has the ID", :unknown_event},
        {"the draft is one the member does not organize", :someone_elses_draft}
      ] do
    test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers 404 when #{label}",
         %{conn: conn, discord_user_id: discord_user_id} do
      expected_body = %{"errors" => %{"detail" => "Not Found"}}
      path = path_for(unquote(scenario), discord_user_id)

      conn = get(conn, path)

      assert json_response(conn, 404) == expected_body
      assert_operation_response(conn, @operation_id)
    end
  end

  # Every reader sees a published event, so the bot learns it is no longer
  # a draft, and answers the click as for any button that no longer works.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers 409 not_a_draft for a published event",
       %{conn: conn, discord_user_id: discord_user_id} do
    organizer_id = register_person!(discord_user_id)
    draft = draft!(organizer_id)
    input = %{event_id: draft.id.value, acting_person_id: organizer_id}
    {:ok, _published} = Server.EventPlanning.publish_event(input, ForumChannelsStubs.WithForum)
    expected_reason = "not_a_draft"

    conn = get(conn, defaults_path(discord_user_id, draft.id.value))

    assert %{"errors" => %{"reason" => ^expected_reason}} = json_response(conn, 409)
    assert_operation_response(conn, @operation_id)
  end

  # Only the bot reads Discord interactions, so only it names members by
  # their Discord ID.
  test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers 403 to a client other than the bot",
       %{conn: conn, discord_user_id: discord_user_id} do
    organizer_id = register_person!(discord_user_id)
    draft = draft!(organizer_id)
    expected_body = %{"errors" => %{"detail" => "Forbidden"}}

    conn =
      conn
      |> put_api_token(:web)
      |> get(defaults_path(discord_user_id, draft.id.value))

    assert json_response(conn, 403) == expected_body
    assert_operation_response(conn, @operation_id)
  end

  for {label, discord_user_id, event_id, pointer} <- [
        {"a Discord user ID that is not a snowflake", "ada",
         "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e", "/discord_user_id"},
        {"an event ID that is not a UUID", "80351110224678912", "picnic", "/event_id"}
      ] do
    test "GET /api/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults answers the 422 the API spec describes to #{label}",
         %{conn: conn} do
      expected_pointers = [unquote(pointer)]

      conn = get(conn, defaults_path(unquote(discord_user_id), unquote(event_id)))

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert Enum.map(fields, & &1["pointer"]) == expected_pointers
      assert_operation_response(conn, @operation_id)
    end
  end

  # A draft drafted by another member, for the member who asks.
  defp path_for(:unknown_member, discord_user_id) do
    draft = draft!(register_person!(unique_snowflake()))
    defaults_path(discord_user_id, draft.id.value)
  end

  defp path_for(:unknown_event, discord_user_id) do
    register_person!(discord_user_id)
    defaults_path(discord_user_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e")
  end

  defp path_for(:someone_elses_draft, discord_user_id) do
    register_person!(discord_user_id)
    draft = draft!(register_person!(unique_snowflake()))
    defaults_path(discord_user_id, draft.id.value)
  end

  # A draft of `organizer_id`'s starting at `starts_at_local` in Tokyo, or
  # with no schedule, a call for interest, for a start of nil.
  defp draft!(
         organizer_id,
         starts_at_local \\ "2999-06-12T18:00",
         drafted_at \\ DateTime.utc_now(),
         mode \\ nil
       ) do
    {:ok, event, :drafted} =
      Server.EventPlanning.draft_event(
        %{
          acting_person_id: organizer_id,
          idempotency_key: "discord-interaction:1300000000000000020",
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: mode || mode(starts_at_local),
          schedule: schedule(starts_at_local)
        },
        Server.EventPlanning.ForumChannelsStubs.WithForum,
        drafted_at
      )

    event
  end

  defp mode(nil = _call_for_interest), do: "call_for_interest"
  defp mode(_starts_at_local), do: "fixed_date"

  defp schedule(nil = _call_for_interest), do: nil

  defp schedule(starts_at_local),
    do: %{starts_at_local: starts_at_local, time_zone: "Asia/Tokyo", duration_minutes: 150}

  defp defaults_path(discord_user_id, event_id),
    do: ~p"/api/persons/discord/#{discord_user_id}/events/#{event_id}/draft-again-defaults"

  defp register_person!(discord_user_id) do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: discord_user_id,
        display_name: "Ada"
      })

    person.id.value
  end
end
