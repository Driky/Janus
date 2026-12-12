defmodule Bot.Discord.Infrastructure.DomainEventStreamParkingTest do
  # The real DomainEventStreamSupervisor, with the real ServerClient as the
  # stream's checkpoint and crash reports, against a fake server that
  # keeps the checkpoint, counts crashes and parks a stream message at the
  # third crash in a row, as the real one does. The stream process crashes
  # on chosen stream messages through the :dispatcher test seam.
  #
  # Not async: the handler supervisor runs under a fixed name, the mocks
  # are global, and the crashing envelope IDs live in the application
  # environment. Each test waits out the real crash restart delay, three
  # times per stream message parked.
  use ExUnit.Case, async: false

  import Bot.Test.DomainEvents
  import Bot.Test.WholeResponse
  import Mox

  alias Bot.Discord.Infrastructure.DomainEventStreamSupervisor
  alias Bot.Discord.Infrastructure.ServerClient
  alias Bot.Test.CrashingDispatcher

  @moduletag :capture_log

  setup :set_mox_global

  @api_token "test-bot-api-token-0123456789abcdef"
  @never 60_000
  @park_after_crashes 3

  # The time budget of each of the stream's calls to the local server:
  # long enough for it to answer even on a loaded machine, as under the
  # parallel gate, so only a server that never answers reaches a timeout.
  # It costs nothing while the server answers.
  @answer_timeout_ms 30_000

  # Three crashes per stream message parked, each waiting the real delay,
  # plus room for a loaded machine, as long as a call's budget.
  @parking_wait 3 * 2_000 + @answer_timeout_ms

  setup do
    test_process = self()

    stub(Bot.DomainEventHandlerMock, :handle_event, fn event ->
      send(test_process, {:handled, event})
      :ok
    end)

    %{bypass: Bypass.open()}
  end

  test "parks a stream message the stream crashes on three times, resumes after it and keeps handling the next ones",
       context do
    before = roster_changed("0193f1a2-0000-7000-8000-000000004001")
    bad = roster_changed("0193f1a2-0000-7000-8000-000000004002")
    next = roster_changed("0193f1a2-0000-7000-8000-000000004003")
    bad_position = "7421-2"
    :ok = CrashingDispatcher.crash_on([bad.id])

    _server =
      start_fake_server(context, [{"7421-1", before}, {bad_position, bad}, {"7421-3", next}])

    supervisor = start_stream_supervisor(context)
    monitor = Process.monitor(supervisor)

    assert_receive {:parked, ^bad_position}, @parking_wait
    assert_receive {:handled, ^next}, @parking_wait
    assert_receive {:stream_served, ^bad_position}, @parking_wait
    assert crash_reports() == [bad_position, bad_position, bad_position]
    refute handled?(bad)
    refute_received {:DOWN, ^monitor, :process, ^supervisor, _reason}
  end

  # A decode bug for one domain event type hits every stream message of
  # that type: the supervisor must not give up however many come in a row.
  @tag timeout: 120_000
  test "parks two stream messages the stream crashes on in a row, its supervisor never giving up",
       context do
    first_bad = roster_changed("0193f1a2-0000-7000-8000-000000004101")
    second_bad = roster_changed("0193f1a2-0000-7000-8000-000000004102")
    next = roster_changed("0193f1a2-0000-7000-8000-000000004103")
    :ok = CrashingDispatcher.crash_on([first_bad.id, second_bad.id])

    _server =
      start_fake_server(context, [
        {"7421-1", first_bad},
        {"7421-2", second_bad},
        {"7421-3", next}
      ])

    supervisor = start_stream_supervisor(context)
    monitor = Process.monitor(supervisor)

    assert_receive {:parked, "7421-1"}, @parking_wait
    assert_receive {:parked, "7421-2"}, @parking_wait
    assert_receive {:handled, ^next}, @parking_wait
    assert_receive {:stream_served, "7421-2"}, @parking_wait
    refute_received {:DOWN, ^monitor, :process, ^supervisor, _reason}
  end

  defp start_stream_supervisor(context) do
    start_supervised!(
      {DomainEventStreamSupervisor,
       base_url: "http://localhost:#{context.bypass.port}",
       api_token: @api_token,
       server_call_timeout: @answer_timeout_ms,
       handlers: [Bot.DomainEventHandlerMock],
       handler_timeout: 1_000,
       retry: @never,
       min_delay: 1,
       max_backoff: @never,
       stall_timeout: @never,
       recent_event_ids: 100,
       recent_event_versions: 100,
       max_pending_bytes: 1_048_576,
       consumer: "bot",
       checkpoints: ServerClient,
       checkpoint_retry: @never,
       parked_stream_messages: ServerClient,
       frozen_events: ServerClient,
       crash_restart_delay: DomainEventStreamSupervisor.min_crash_restart_delay(),
       dispatcher: CrashingDispatcher}
    )
  end

  # A server as the bot sees it: it keeps the stream's checkpoint, counts the
  # crashes the bot reports in a row at one position and, at the third, parks
  # the stream message there, saving the checkpoint at it and starting the count
  # over; it streams the stream messages past the Last-Event-ID it gets. It
  # tells the test process of every crash reported, every stream message
  # parked, and once it wrote a stream response whole, with the Last-Event-ID
  # it answered: a test waits for the last response before it ends, so that
  # stopping the stream does not cut a response Bypass still serves.
  defp start_fake_server(context, events) do
    test_process = self()
    initial = %{checkpoint: nil, crash: nil, events: events}
    server = start_supervised!({Agent, fn -> initial end})

    Bypass.stub(
      context.bypass,
      "GET",
      "/api/domain-events/consumers/bot/position",
      whole(fn conn ->
        body = checkpoint_body(Agent.get(server, & &1.checkpoint))
        json(conn, 200, body)
      end)
    )

    Bypass.stub(
      context.bypass,
      "PUT",
      "/api/domain-events/consumers/bot/position",
      whole(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        %{"position" => position} = JSON.decode!(body)
        Agent.update(server, &%{&1 | checkpoint: position})
        json(conn, 200, %{"consumer" => "bot", "position" => position})
      end)
    )

    Bypass.stub(
      context.bypass,
      "POST",
      "/api/domain-events/consumers/bot/crashes",
      whole(fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        %{"position" => position} = JSON.decode!(body)
        send(test_process, {:crash_reported, position})
        crashes = Agent.get_and_update(server, &count_crash(&1, position))
        parked = crashes >= @park_after_crashes
        if parked, do: send(test_process, {:parked, position})

        json(conn, 200, %{
          "consumer" => "bot",
          "position" => position,
          "crashes" => crashes,
          "parked" => parked
        })
      end)
    )

    Bypass.stub(
      context.bypass,
      "GET",
      "/api/domain-events",
      whole(fn conn ->
        last_event_id = List.first(Plug.Conn.get_req_header(conn, "last-event-id"))
        past = events_past(Agent.get(server, & &1.events), last_event_id)

        chunks =
          for {position, event} <- past,
              do: "id: #{position}\ndata: #{roster_changed_json(event.id)}\n\n"

        conn = write_chunks(conn, chunks ++ ["retry: #{@never}\n\n"])
        send(test_process, {:stream_served, last_event_id})
        conn
      end)
    )

    server
  end

  # Counts a crash in a row at `position`; the third parks the stream
  # message there: the checkpoint moves to it and the count starts over.
  defp count_crash(state, position) do
    crashes =
      case state.crash do
        {^position, crashes} -> crashes + 1
        _other_position -> 1
      end

    if crashes >= @park_after_crashes,
      do: {crashes, %{state | checkpoint: position, crash: nil}},
      else: {crashes, %{state | crash: {position, crashes}}}
  end

  defp checkpoint_body(nil = _checkpoint), do: %{"consumer" => "bot"}
  defp checkpoint_body(checkpoint), do: %{"consumer" => "bot", "position" => checkpoint}

  # The stream messages after the one at `last_event_id`, or all of them without
  # it.
  defp events_past(events, last_event_id) do
    case Enum.find_index(events, fn {position, _event} -> position == last_event_id end) do
      nil -> events
      index -> Enum.drop(events, index + 1)
    end
  end

  defp json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, JSON.encode!(body))
  end

  # Writes the chunks in one write: the stream may crash on what one of
  # them holds, and a write after that would wait for Cowboy forever (see
  # Bot.Test.WholeResponse).
  defp write_chunks(conn, chunks) do
    conn =
      conn
      |> Plug.Conn.put_resp_content_type("text/event-stream", nil)
      |> Plug.Conn.send_chunked(200)

    {:ok, conn} = Plug.Conn.chunk(conn, chunks)
    conn
  end

  # The positions of the crashes reported so far, in order.
  defp crash_reports do
    receive do
      {:crash_reported, position} -> [position | crash_reports()]
    after
      0 -> []
    end
  end

  defp handled?(event) do
    receive do
      {:handled, ^event} -> true
    after
      0 -> false
    end
  end
end
