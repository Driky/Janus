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
      conn = Plug.Conn.send_resp(conn, 200, "")
      send(test_process, {:request, conn.req_headers})
      conn
    end)

    start_stream(context, [])

    assert_receive {:request, headers}
    assert {"accept", "text/event-stream"} in headers
    assert {"authorization", "Bearer #{@api_token}"} in headers
    refute List.keymember?(headers, "last-event-id", 0)
  end

  test "hands each event the stream delivers to the handlers", %{bypass: bypass} = context do
    event_id = "0193f1a2-0000-7000-8000-000000000101"
    expected_event = roster_changed(event_id)
    body = "retry: #{@never}\n\nid: 1\ndata: #{roster_changed_json(event_id)}\n\n"

    Bypass.expect_once(bypass, "GET", @stream_path, serve([body]))
    expect_handled(Bot.DomainEventHandlerMock)

    start_stream(context, handlers: [Bot.DomainEventHandlerMock])

    assert_receive {:handled, Bot.DomainEventHandlerMock, ^expected_event}
    assert_receive :served
  end

  test "resumes after the last event it handled with Last-Event-ID when the stream ends",
       context do
    first_id = "0193f1a2-0000-7000-8000-000000000201"
    second_id = "0193f1a2-0000-7000-8000-000000000203"
    last_sequence = "3"
    reconnect_delay = 10

    first_response =
      {:end,
       [message("1", roster_changed_json(first_id)), message("3", roster_changed_json(second_id))]}

    serve_script(context, [first_response])
    stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> :ok end)

    start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

    assert_receive {:request, first_headers}
    refute List.keymember?(first_headers, "last-event-id", 0)
    assert_receive {:request, second_headers}
    assert {"last-event-id", last_sequence} in second_headers
    finish(context)
  end

  defp message(id, data), do: "id: #{id}\ndata: #{data}\n\n"

  # Answers the requests in turn with the responses in `responses`, then
  # holds the next one open until `finish/1`:
  #
  # - `{:end, chunks}`: a 200 that writes the chunks, then ends, as the
  #   server's stream does when it shuts down.
  #
  # Each request is reported to the test process as `{:request, headers}`.
  defp serve_script(context, responses) do
    test_process = self()
    script = start_supervised!({Agent, fn -> responses end})

    Bypass.expect(context.bypass, "GET", @stream_path, fn conn ->
      send(test_process, {:request, conn.req_headers})
      response = Agent.get_and_update(script, &next_response/1)
      respond(conn, response, test_process)
    end)
  end

  defp next_response([response | rest]), do: {response, rest}
  defp next_response([]), do: {:hold, []}

  defp respond(conn, {:end, chunks}, test_process) do
    conn = write_chunks(conn, chunks)
    send(test_process, :served)
    conn
  end

  defp respond(conn, :hold, test_process) do
    conn = Plug.Conn.send_chunked(conn, 200)
    send(test_process, {:holding, self()})
    receive do: (:release -> :ok)
    send(test_process, :served)
    conn
  end

  defp write_chunks(conn, chunks) do
    conn = Plug.Conn.send_chunked(conn, 200)

    Enum.reduce(chunks, conn, fn chunk, conn ->
      {:ok, conn} = Plug.Conn.chunk(conn, chunk)
      conn
    end)
  end

  # Waits for the response held open after the script, stops the stream so
  # that it sends no more requests, then lets the held response end: the
  # test then ends with no response Bypass still serves.
  defp finish(_context) do
    assert_receive {:holding, held_response}
    stop_supervised!(DomainEventStream)
    send(held_response, :release)
    assert_receive :served
  end

  # Answers like the server: a chunked 200 that writes each chunk, then
  # ends, as the server's stream does when it shuts down. It tells the test
  # process once it wrote them all: a test waits for it before it ends, so
  # that stopping the stream does not cut a response Bypass still serves.
  defp serve(chunks) do
    test_process = self()

    fn conn ->
      conn = Plug.Conn.send_chunked(conn, 200)

      conn =
        Enum.reduce(chunks, conn, fn chunk, conn ->
          {:ok, conn} = Plug.Conn.chunk(conn, chunk)
          conn
        end)

      send(test_process, :served)
      conn
    end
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
      handler_timeout: 1_000,
      retry: @never
    ]

    start_supervised!({DomainEventStream, Keyword.merge(defaults, options)})
  end
end
