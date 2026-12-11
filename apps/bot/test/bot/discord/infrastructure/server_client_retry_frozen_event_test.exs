defmodule Bot.Discord.Infrastructure.ServerClientRetryFrozenEventTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.ServerClient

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

    assert ServerClient.retry_frozen_event(@event_id) == :ok
    assert_received :asked
  end
end
