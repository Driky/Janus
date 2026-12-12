defmodule Bot.Discord.Infrastructure.ServerClientEventsByNameTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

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
            "duration_minutes" => 180,
            "tentative" => false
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

    result = ServerClient.find_events_by_name(@user_id, @server_id, name, @answer_timeout_ms)

    assert_received {:query, ^expected_query}
    assert result == {:ok, expected_entries}
  end

  # The generated client refuses a status the API does not list, which
  # would fail every suggestion: Going and Can't make it are listed.
  for status <- ["going", "declined"] do
    test "find_events_by_name reads the member's status when it is #{status}", %{bypass: bypass} do
      expected_statuses = [unquote(status)]

      body =
        JSON.encode!([
          %{
            "event_id" => @event_id,
            "title" => "Board games night",
            "status" => "scheduled",
            "mode" => "fixed_date",
            "schedule" => nil,
            "participation_status" => unquote(status)
          }
        ])

      Bypass.expect_once(
        bypass,
        "GET",
        "/api/persons/discord/#{@user_id}/discord-servers/#{@server_id}/events",
        fn conn -> respond(conn, 200, body) end
      )

      {:ok, entries} =
        ServerClient.find_events_by_name(@user_id, @server_id, "games", @answer_timeout_ms)

      assert Enum.map(entries, & &1.participation_status) == expected_statuses
    end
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
          with_log(fn ->
            ServerClient.find_events_by_name(@user_id, @server_id, name, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line, log =~ name} ==
                 {{:error, expected_reason}, true, false}
      end
    end
  end

  # The autocomplete must be answered within Discord's 3 seconds, so the
  # read gives up early: a server that never answers ends it, as
  # unavailable, logged without the name.
  test "find_events_by_name gives up when the server does not answer in time, logging why without the name",
       %{bypass: bypass, base_url: base_url} do
    name = "secret plans"
    timeout_ms = 200
    expected_reason = :unavailable

    expected_line =
      "[warning] Finding the events by name of Discord server #{@server_id} for Discord " <>
        "user #{@user_id} at #{base_url} failed: it did not answer within #{timeout_ms} ms"

    never_answer(bypass)

    {result, log} =
      with_log(fn -> ServerClient.find_events_by_name(@user_id, @server_id, name, timeout_ms) end)

    assert {result, log =~ expected_line, log =~ name} == {{:error, expected_reason}, true, false}
  end

  # Janus.Client formats a crash in the request's process with its
  # arguments, the query holding the name among them, so the line says it
  # crashed and nothing more.
  test "find_events_by_name logs a crashed request without its details, which hold the name",
       %{base_url: base_url} do
    name = "secret plans"
    timeout_ms = 200
    expected_reason = :rejected

    expected_line =
      "[warning] Finding the events by name of Discord server #{@server_id} for Discord " <>
        "user #{@user_id} at #{base_url} failed: the request crashed."

    {result, log} =
      with_log(fn ->
        ServerClient.find_events_by_name(@user_id, @server_id, name, timeout_ms,
          client: Bot.CrashedRequestTransport
        )
      end)

    assert {result, log =~ expected_line, log =~ name} == {{:error, expected_reason}, true, false}
  end

  # The request stays open until the test ends, so only the timeout ends
  # the read.
  defp never_answer(bypass) do
    test_pid = self()
    Bypass.pass(bypass)

    Bypass.stub(
      bypass,
      "GET",
      "/api/persons/discord/#{@user_id}/discord-servers/#{@server_id}/events",
      fn conn ->
        test_ref = Process.monitor(test_pid)

        receive do
          {:DOWN, ^test_ref, :process, ^test_pid, _reason} -> conn
        end
      end
    )
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
