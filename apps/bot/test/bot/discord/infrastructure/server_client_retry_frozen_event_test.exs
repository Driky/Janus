defmodule Bot.Discord.Infrastructure.ServerClientRetryFrozenEventTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass}
  end

  # The bot's stream reads under the consumer bot (config/config.exs), so
  # it asks for the retry of an Event frozen for that consumer.
  test "asks the server for the next retry of the Event frozen for the bot's stream now", %{
    bypass: bypass
  } do
    retry_path = "/api/domain-events/consumers/bot/frozen-events/#{@event_id}/retry"
    test_process = self()

    Bypass.expect_once(bypass, "POST", retry_path, fn conn ->
      send(test_process, :asked)
      Plug.Conn.resp(conn, 204, "")
    end)

    assert ServerClient.retry_frozen_event(@event_id, @answer_timeout_ms) == :ok
    assert_received :asked
  end

  # Nothing goes wrong for the organizer: the server retries on its
  # schedule all the same. The log says why it was not asked for now.
  test "logs a warning naming the Event when the server fails, and returns the reason", %{
    bypass: bypass
  } do
    retry_path = "/api/domain-events/consumers/bot/frozen-events/#{@event_id}/retry"
    expected_start = "[warning] Asking for the next retry of frozen Event #{@event_id} now at "

    Bypass.expect_once(bypass, "POST", retry_path, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.resp(503, JSON.encode!(%{"errors" => %{"detail" => "Service Unavailable"}}))
    end)

    {result, log} =
      with_log(fn -> ServerClient.retry_frozen_event(@event_id, @answer_timeout_ms) end)

    assert {result, log =~ expected_start} == {{:error, {:unexpected_status, 503}}, true}
  end
end
