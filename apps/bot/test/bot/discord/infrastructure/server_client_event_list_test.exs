defmodule Bot.Discord.Infrastructure.ServerClientEventListTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @server_id "1100000000000000001"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  test "list_events reads the first page of the Discord server's events as the Person may see them",
       %{bypass: bypass} do
    expected_query = %{"acting_person_id" => @person_id}

    body =
      JSON.encode!(%{
        "events" => [
          %{
            "event_id" => @event_id,
            "title" => "Board games night",
            "status" => "scheduled",
            "mode" => "fixed_date",
            "schedule" => %{
              "starts_at" => "2026-12-12T18:00:00Z",
              "ends_at" => "2026-12-12T21:00:00Z",
              "time_zone" => "Europe/Paris",
              "duration_minutes" => 180,
              "tentative" => false
            },
            "participation_status" => "interested"
          }
        ],
        "has_older" => true,
        "has_newer" => false
      })

    expected_page = %EventListPage{
      entries: [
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
        }
      ],
      has_older: true,
      has_newer: false
    }

    test_process = self()

    Bypass.expect_once(bypass, "GET", "/api/discord-servers/#{@server_id}/events", fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_process, {:query, conn.query_params})
      respond(conn, 200, body)
    end)

    result = ServerClient.list_events(@server_id, @person_id, :first, @answer_timeout_ms)

    assert_received {:query, ^expected_query}
    assert result == {:ok, expected_page}
  end

  # The generated client refuses a status the API does not list, which
  # would fail the whole page: Going and Can't make it are listed.
  for status <- ["going", "declined"] do
    test "list_events reads the Person's status when it is #{status}", %{bypass: bypass} do
      expected_statuses = [unquote(status)]

      body =
        JSON.encode!(%{
          "events" => [
            %{
              "event_id" => @event_id,
              "title" => "Board games night",
              "status" => "scheduled",
              "mode" => "fixed_date",
              "schedule" => nil,
              "participation_status" => unquote(status)
            }
          ],
          "has_older" => false,
          "has_newer" => false
        })

      Bypass.expect_once(bypass, "GET", "/api/discord-servers/#{@server_id}/events", fn conn ->
        respond(conn, 200, body)
      end)

      {:ok, page} = ServerClient.list_events(@server_id, @person_id, :first, @answer_timeout_ms)

      assert Enum.map(page.entries, & &1.participation_status) == expected_statuses
    end
  end

  # The Older button carries the oldest event of the page it sits under,
  # the Newer button its newest.
  for {page, parameter} <- [{:older_than, "older_than"}, {:newer_than, "newer_than"}] do
    test "list_events reads the page #{parameter} an event", %{bypass: bypass} do
      expected_query = %{"acting_person_id" => @person_id, unquote(parameter) => @event_id}
      body = JSON.encode!(%{"events" => [], "has_older" => false, "has_newer" => true})
      expected_page = %EventListPage{entries: [], has_older: false, has_newer: true}
      test_process = self()

      Bypass.expect_once(bypass, "GET", "/api/discord-servers/#{@server_id}/events", fn conn ->
        conn = Plug.Conn.fetch_query_params(conn)
        send(test_process, {:query, conn.query_params})
        respond(conn, 200, body)
      end)

      result =
        ServerClient.list_events(
          @server_id,
          @person_id,
          {unquote(page), @event_id},
          @answer_timeout_ms
        )

      assert_received {:query, ^expected_query}
      assert result == {:ok, expected_page}
    end
  end

  describe "list_events gives a coarse reason and logs why it failed" do
    for {label, status, body, expected_reason} <- [
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected},
          {"a refused request", 422, ~s({"errors":{"detail":"Unprocessable"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Listing the events of Discord server #{@server_id} for Person " <>
            "#{@person_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "GET",
          "/api/discord-servers/#{@server_id}/events",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.list_events(@server_id, @person_id, :first, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
