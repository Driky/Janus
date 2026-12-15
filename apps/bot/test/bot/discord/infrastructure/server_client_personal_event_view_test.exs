defmodule Bot.Discord.Infrastructure.ServerClientPersonalEventViewTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @web_only_person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"

  # A call for interest, as the server answers it inside the view.
  @event %{
    "event_id" => @event_id,
    "discord_server_id" => "1100000000000000001",
    "status" => "gauging_interest",
    "title" => "Picnic by the lake",
    "description" => "Bring something to share.",
    "mode" => "call_for_interest",
    "schedule" => nil,
    "place" => nil,
    "forum_post" => nil,
    "organizer_ids" => [@person_id],
    "organizers" => [],
    "participation_counts" => %{"interested" => 2, "going" => 0, "declined" => 0},
    "frozen" => false
  }

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  test "get_personal_event_view reads the view of the acting Person: the event, their status and the roster",
       %{bypass: bypass} do
    expected_query = %{"acting_person_id" => @person_id}

    body =
      JSON.encode!(%{
        "event" => @event,
        "participation_status" => "interested",
        "roster" => [
          %{
            "person_id" => @web_only_person_id,
            "display_name" => "Bea",
            "discord_user_id" => nil,
            "status" => "interested"
          },
          %{
            "person_id" => @person_id,
            "display_name" => "Ada",
            "discord_user_id" => "80351110224678912",
            "status" => "interested"
          }
        ]
      })

    expected_view = %PersonalEventView{
      person_id: @person_id,
      event: %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "gauging_interest",
        mode: :call_for_interest,
        schedule: nil,
        place: nil,
        discord_server_id: "1100000000000000001",
        forum_post: nil,
        organizers: [],
        interested_count: 2
      },
      participation_status: "interested",
      roster: [
        %RosterParticipant{
          person_id: @web_only_person_id,
          display_name: "Bea",
          discord_user_id: nil,
          status: "interested"
        },
        %RosterParticipant{
          person_id: @person_id,
          display_name: "Ada",
          discord_user_id: "80351110224678912",
          status: "interested"
        }
      ]
    }

    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/events/#{@event_id}/personal-view", fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_process, {:query, conn.query_params})
      respond(conn, 200, body)
    end)

    result = ServerClient.get_personal_event_view(@event_id, @person_id, @answer_timeout_ms)

    assert_received {:query, ^expected_query}
    assert result == {:ok, expected_view}
  end

  describe "get_personal_event_view gives a coarse reason and logs why it failed" do
    for {label, status, body, expected_reason} <- [
          {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Reading the personal event view of event #{@event_id} for Person " <>
            "#{@person_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/events/#{@event_id}/personal-view",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.get_personal_event_view(@event_id, @person_id, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    # The generated client decodes the participation statuses as the API
    # lists them, so far `interested`, `going`, `declined` and
    # `withdrawn`, the last two for the Person's own status only. A server
    # deployed ahead of the bot with a status the bot does not know yet,
    # such as Removed, is refused until the bot is redeployed with the
    # contract that adds it.
    for {label, participation_status, roster_status} <- [
          {"the Person's own status", "removed", "interested"},
          {"a participant's status on the roster", "interested", "removed"}
        ] do
      test "when the server gives a participation status the API does not list yet as #{label}",
           %{bypass: bypass, base_url: base_url} do
        expected_reason = :rejected

        expected_line =
          "[warning] Reading the personal event view of event #{@event_id} for Person " <>
            "#{@person_id} at #{base_url} failed: "

        body =
          JSON.encode!(%{
            "event" => @event,
            "participation_status" => unquote(participation_status),
            "roster" => [
              %{
                "person_id" => @person_id,
                "display_name" => "Ada",
                "discord_user_id" => "80351110224678912",
                "status" => unquote(roster_status)
              }
            ]
          })

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/events/#{@event_id}/personal-view",
          &respond(&1, 200, body)
        )

        {result, log} =
          with_log(fn ->
            ServerClient.get_personal_event_view(@event_id, @person_id, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    test "when the server cannot be reached", %{bypass: bypass} do
      expected_reason = :unavailable
      Bypass.down(bypass)

      {result, _log} =
        with_log(fn ->
          ServerClient.get_personal_event_view(@event_id, @person_id, @answer_timeout_ms)
        end)

      assert result == {:error, expected_reason}
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
