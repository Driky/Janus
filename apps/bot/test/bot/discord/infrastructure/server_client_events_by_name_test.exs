defmodule Bot.Discord.Infrastructure.ServerClientEventsByNameTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ServerClient

  @user_id "80351110224678912"
  @server_id "1100000000000000001"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @call_for_interest_id "0193f1a2-7b3c-7def-8123-456789abcde0"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  test "find_events_by_name reads the events of the Discord server whose title contains the name, as the member may see them",
       %{bypass: bypass} do
    name = "games"
    expected_query = %{"name" => name}

    body =
      JSON.encode!([
        %{
          "event_id" => @event_id,
          "title" => "Board games night",
          "status" => "scheduled",
          "mode" => "fixed_date",
          "schedule" => %{
            "starts_at" => "2026-12-12T18:00:00Z",
            "ends_at" => "2026-12-12T21:00:00Z",
            "time_zone" => "Europe/Paris",
            "duration_minutes" => 180
          },
          "participation_status" => "interested"
        },
        %{
          "event_id" => @call_for_interest_id,
          "title" => "Board games weekend",
          "status" => "gauging_interest",
          "mode" => "call_for_interest",
          "schedule" => nil,
          "participation_status" => nil
        }
      ])

    expected_entries = [
      %EventListEntry{
        event_id: @event_id,
        title: "Board games night",
        status: "scheduled",
        mode: :fixed_date,
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        },
        participation_status: "interested"
      },
      %EventListEntry{
        event_id: @call_for_interest_id,
        title: "Board games weekend",
        status: "gauging_interest",
        mode: :call_for_interest,
        schedule: nil,
        participation_status: nil
      }
    ]

    test_process = self()

    Bypass.expect_once(
      bypass,
      "GET",
      "/api/persons/discord/#{@user_id}/discord-servers/#{@server_id}/events",
      fn conn ->
        conn = Plug.Conn.fetch_query_params(conn)
        send(test_process, {:query, conn.query_params})
        respond(conn, 200, body)
      end
    )

    result = ServerClient.find_events_by_name(@user_id, @server_id, name)

    assert_received {:query, ^expected_query}
    assert result == {:ok, expected_entries}
  end

  # The name is what the member typed, which no log line carries.
  describe "find_events_by_name gives a coarse reason and logs why it failed, without the name" do
    for {label, status, body, expected_reason} <- [
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected},
          {"a refused request", 422, ~s({"errors":{"detail":"Unprocessable"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        name = "secret plans"
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Finding the events by name of Discord server #{@server_id} for Discord " <>
            "user #{@user_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/persons/discord/#{@user_id}/discord-servers/#{@server_id}/events",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn -> ServerClient.find_events_by_name(@user_id, @server_id, name) end)

        assert {result, log =~ expected_line, log =~ name} ==
                 {{:error, expected_reason}, true, false}
      end
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
