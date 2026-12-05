defmodule Bot.Discord.Infrastructure.DomainEventStreamTest do
  # The stream process against a local HTTP server, started by Bypass, that
  # answers like the server's GET /api/domain-events.
  #
  # Not async: the handlers run in tasks of the stream process, which starts
  # reading before a test could allow it to use a private mock, so the
  # mocks are global.
  use ExUnit.Case, async: false

  import Bot.Test.DomainEvents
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

  test "hands each event the stream delivers to the handlers", %{bypass: bypass} = context do
    event_id = "0193f1a2-0000-7000-8000-000000000101"
    expected_event = roster_changed(event_id)
    body = "retry: #{@never}\n\nid: 1\ndata: #{roster_changed_json(event_id)}\n\n"

    Bypass.expect_once(bypass, "GET", @stream_path, fn conn -> stream(conn, [body]) end)
    expect_handled(Bot.DomainEventHandlerMock)

    start_stream(context, handlers: [Bot.DomainEventHandlerMock])

    assert_receive {:handled, Bot.DomainEventHandlerMock, ^expected_event}
  end

  # Answers like the server: a chunked 200 that writes each chunk, then
  # ends, as the server's stream does when it shuts down.
  defp stream(conn, chunks) do
    conn = Plug.Conn.send_chunked(conn, 200)

    Enum.reduce(chunks, conn, fn chunk, conn ->
      {:ok, conn} = Plug.Conn.chunk(conn, chunk)
      conn
    end)
  end

  # The handler tells the test process about every event it gets.
  defp expect_handled(handler, times \\ 1) do
    test_process = self()

    expect(handler, :handle_event, times, fn event ->
      send(test_process, {:handled, handler, event})
      :ok
    end)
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
