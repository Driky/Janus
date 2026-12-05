defmodule Bot.Discord.Infrastructure.DomainEventStreamTest do
  # The stream process against a local HTTP server, started by Bypass, that
  # answers like the server's GET /api/domain-events.
  #
  # Not async: the handlers run in tasks of the stream process, which starts
  # reading before a test could allow it to use a private mock, so the
  # mocks are global.
  use ExUnit.Case, async: false

  import Mox

  alias Bot.Discord.Infrastructure.DomainEventStream

  setup :set_mox_global
  setup :verify_on_exit!

  @api_token "test-bot-api-token-0123456789abcdef"
  @stream_path "/api/domain-events"

  # Long enough that no test waits for it, unless it asks for less.
  @never 60_000

  setup do
    {:ok, bypass: Bypass.open(), task_supervisor: start_supervised!(Task.Supervisor)}
  end

  test "asks the server for its event stream with the API token and no position on first connect",
       %{bypass: bypass} = context do
    test_process = self()

    Bypass.expect_once(bypass, "GET", @stream_path, fn conn ->
      send(test_process, {:request, conn.req_headers})
      Plug.Conn.resp(conn, 200, "")
    end)

    start_stream(context, retry: @never)

    assert_receive {:request, headers}
    assert {"accept", "text/event-stream"} in headers
    assert {"authorization", "Bearer #{@api_token}"} in headers
    refute List.keymember?(headers, "last-event-id", 0)
  end

  defp start_stream(context, options) do
    defaults = [
      base_url: "http://localhost:#{context.bypass.port}",
      api_token: @api_token,
      handlers: [],
      task_supervisor: context.task_supervisor,
      handler_timeout: 1_000
    ]

    start_supervised!({DomainEventStream, Keyword.merge(defaults, options)})
  end
end
