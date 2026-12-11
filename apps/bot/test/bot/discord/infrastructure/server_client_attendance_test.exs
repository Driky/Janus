defmodule Bot.Discord.Infrastructure.ServerClientAttendanceTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.ServerClient

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "confirm_attendance" do
    # Going is the participant's own, whatever their role in the event's
    # Discord server, so the member's Discord server does not go with it.
    test "posts the acting Person, with no Discord server, and says the server recorded it",
         %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id}
      test_process = self()

      Bypass.expect_once(
        bypass,
        "POST",
        "/api/events/#{@event_id}/confirm-attendance",
        fn conn ->
          {:ok, body, conn} = Plug.Conn.read_body(conn)
          send(test_process, {:sent, JSON.decode!(body)})
          respond(conn, 200, participation_body())
        end
      )

      result = ServerClient.confirm_attendance(@event_id, @person_id)

      assert_received {:sent, ^expected_body}
      assert result == :ok
    end
  end

  # A first attempt that failed on the server's side may still have
  # committed; the server answers a repeat confirmation the same and
  # records nothing more, so the retry is safe either way.
  @tag :capture_log
  test "confirm_attendance tries once more when the server fails, saying the server recorded it after the retry",
       %{bypass: bypass} do
    answers = [
      {503, ~s({"errors":{"detail":"Service Unavailable"}})},
      {200, participation_body()}
    ]

    answers = start_supervised!({Agent, fn -> answers end})

    Bypass.expect(bypass, "POST", "/api/events/#{@event_id}/confirm-attendance", fn conn ->
      {status, answer} = Agent.get_and_update(answers, fn [next | later] -> {next, later} end)
      respond(conn, status, answer)
    end)

    result = ServerClient.confirm_attendance(@event_id, @person_id)

    assert result == :ok
  end

  describe "confirm_attendance gives a coarse reason and logs why the server did not record it" do
    for {label, status, body, expected_reason} <- [
          {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"a draft its organizer sees", 409,
           ~s({"errors":{"detail":"Not published.","reason":"not_published"}}), :not_published},
          {"an event that no longer takes Going", 409,
           ~s({"errors":{"detail":"No longer open.","reason":"no_longer_open"}}),
           :no_longer_open},
          {"an event not scheduled yet", 409,
           ~s({"errors":{"detail":"Not scheduled.","reason":"not_scheduled"}}), :not_scheduled},
          {"a Person not on the roster", 409,
           ~s({"errors":{"detail":"Not on the roster.","reason":"not_on_roster"}}),
           :not_on_roster},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected},
          {"a refusal of the bot's request", 422, ~s({"errors":{"detail":"x"}}), :rejected},
          {"a conflict it does not describe", 409, ~s({"errors":{"detail":"Conflict"}}),
           :rejected},
          # A reason a newer server adds is outside the enum the client
          # decodes, so the body is kept raw, as for any refusal.
          {"a conflict reason it does not know", 409,
           ~s({"errors":{"detail":"Full.","reason":"full"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Confirming the attendance of Person #{@person_id} at event #{@event_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "POST",
          "/api/events/#{@event_id}/confirm-attendance",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn -> ServerClient.confirm_attendance(@event_id, @person_id) end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end
  end

  # The server committed the first attempt but answered after the bot gave
  # up on it: the retry gets the same answer, so the member is not told
  # they are not Going while the card counts them.
  @tag :capture_log
  test "confirm_attendance tries once more when the server does not answer in time, saying the server recorded it",
       %{bypass: bypass} do
    timeout_ms = 200
    test_pid = self()

    answers = [
      &wait_for_the_test_to_end(&1, test_pid),
      &respond(&1, 200, participation_body())
    ]

    answers = start_supervised!({Agent, fn -> answers end})

    Bypass.pass(bypass)

    Bypass.stub(bypass, "POST", "/api/events/#{@event_id}/confirm-attendance", fn conn ->
      answer = Agent.get_and_update(answers, fn [next | later] -> {next, later} end)
      answer.(conn)
    end)

    result = ServerClient.confirm_attendance(@event_id, @person_id, timeout_ms)

    assert result == :ok
  end

  # The first attempt may have committed after the bot gave up on it. A
  # retry could land after a newer click of the same member, Interested,
  # and take them back to Going, so the call is never tried again: the
  # member is told to click again, which is their latest answer.
  @tag :capture_log
  test "confirm_attendance does not try again when the server does not answer in time, saying it is unavailable",
       %{bypass: bypass} do
    timeout_ms = 200
    expected_reason = :unavailable
    test_pid = self()

    answers = [
      &wait_for_the_test_to_end(&1, test_pid),
      &respond(&1, 200, participation_body())
    ]

    answers = start_supervised!({Agent, fn -> answers end})

    Bypass.pass(bypass)

    Bypass.stub(bypass, "POST", "/api/events/#{@event_id}/confirm-attendance", fn conn ->
      answer = Agent.get_and_update(answers, fn [next | later] -> {next, later} end)
      answer.(conn)
    end)

    result = ServerClient.confirm_attendance(@event_id, @person_id, timeout_ms)

    assert result == {:error, expected_reason}
  end

  # Two attempts, each logged, then the member is told to try again.
  describe "confirm_attendance says the server is unavailable when the retry fails too" do
    for {label, status} <- [
          {"fails", 503},
          {"limits the bot's rate", 429},
          {"gives up waiting for the request", 408}
        ] do
      test "when it #{label} twice", %{bypass: bypass, base_url: base_url} do
        expected_line =
          "[warning] Confirming the attendance of Person #{@person_id} at event #{@event_id} at #{base_url} failed: "

        expected_lines = 2

        Bypass.expect(
          bypass,
          "POST",
          "/api/events/#{@event_id}/confirm-attendance",
          &respond(&1, unquote(status), ~s({"errors":{}}))
        )

        {result, log} =
          with_log(fn -> ServerClient.confirm_attendance(@event_id, @person_id) end)

        assert {result, length(String.split(log, expected_line)) - 1} ==
                 {{:error, :unavailable}, expected_lines}
      end
    end

    test "when it cannot be reached", %{bypass: bypass} do
      expected_reason = :unavailable
      Bypass.down(bypass)

      {result, _log} =
        with_log(fn -> ServerClient.confirm_attendance(@event_id, @person_id) end)

      assert result == {:error, expected_reason}
    end
  end

  defp wait_for_the_test_to_end(conn, test_pid) do
    test_ref = Process.monitor(test_pid)

    receive do
      {:DOWN, ^test_ref, :process, ^test_pid, _reason} -> conn
    end
  end

  defp participation_body do
    JSON.encode!(%{"event_id" => @event_id, "person_id" => @person_id, "status" => "going"})
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
