defmodule Bot.Discord.Infrastructure.DomainEventStreamTest do
  # The stream process against a local HTTP server, started by Bypass, that
  # answers like the server's GET /api/domain-events.
  #
  # Not async: the handlers run in tasks of the stream process, which starts
  # reading before a test could allow it to use a private mock, so the
  # mocks are global.
  use ExUnit.Case, async: false

  # The stream logs as it connects, reconnects, freezes an Event and holds
  # back its stream messages: every test captures it, so `mix test` prints
  # it only for a test that failed. The tests that check a line capture it
  # themselves.
  @moduletag :capture_log

  import Bot.Test.DomainEvents
  import Bot.Test.WholeResponse
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Infrastructure.DomainEventStream
  alias Bot.Discord.Infrastructure.ServerClient
  alias Bot.Test.CrashingDispatcher
  alias Bot.Test.LogForwarder

  setup :set_mox_global
  setup :verify_on_exit!

  @api_token "test-bot-api-token-0123456789abcdef"
  @stream_path "/api/domain-events"

  # Long enough that no test waits for it, unless it asks for less.
  @never 60_000

  # How long a test waits for what crosses the network: a request, a
  # response, a reconnect delay. Long enough for the local server to answer
  # even on a loaded machine, as under the parallel gate, so only what
  # never comes runs it out. It costs nothing while what it waits for comes.
  @network_wait 30_000

  # The time budget of each of the stream's calls to the local server, its
  # checkpoint's included, where a test has them go to the server rather
  # than to a mock: as long as the test waits for them.
  @answer_timeout_ms @network_wait

  # The server keeps the stream's checkpoint, which the tests reach
  # through a mock of the port: unless a test says otherwise, there is
  # none, and every save and reset succeeds.
  setup do
    stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn _consumer, _connection ->
      {:ok, nil}
    end)

    stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn _consumer, _position, _conn ->
      :ok
    end)

    stub(Bot.StreamCheckpointsMock, :reset_stream_checkpoint, fn _consumer, _conn -> :ok end)

    {:ok, bypass: Bypass.open(), task_supervisor: start_supervised!(Task.Supervisor)}
  end

  describe "its checkpoint" do
    # Each call to the server takes the base URL and API token the stream
    # was given, and the time it may take when the stream was given one;
    # without it, the client keeps its own (ServerClient.stream_call_timeout/0).
    for {label, options, expected_timeout} <- [
          {"the time its calls may take, when it was given one", [server_call_timeout: 1_234],
           [timeout: 1_234]},
          {"no time of its own, when it was given none", [], []}
        ] do
      test "hands its calls to the server its base URL, API token and #{label}", context do
        test_process = self()

        expected_connection =
          [base_url: "http://localhost:#{context.bypass.port}", api_token: @api_token] ++
            unquote(expected_timeout)

        stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn "bot", connection ->
          send(test_process, {:loading_with, connection})
          {:ok, nil}
        end)

        serve_script(context, [])

        start_stream(context, unquote(options))

        assert_receive {:loading_with, ^expected_connection}, @network_wait
        finish(context)
      end
    end

    test "resumes after the checkpoint it loads before its first connect", context do
      checkpoint = "742-18"

      stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn "bot", _connection ->
        {:ok, checkpoint}
      end)

      serve_script(context, [])

      start_stream(context, [])

      assert_receive {:request, headers}, @network_wait
      assert {"last-event-id", checkpoint} in headers
      finish(context)
    end

    # Reading from the start would replay the whole outbox, the very thing
    # the checkpoint prevents: until the load succeeds, the stream does not
    # connect, and it tries the load again as it would a failed connect.
    test "connects only once its checkpoint loaded, trying the load again after a failed one",
         context do
      checkpoint = "742-18"
      reconnect_delay = 10

      Bot.StreamCheckpointsMock
      |> expect(:load_stream_checkpoint, fn "bot", _connection -> {:error, :unreachable} end)
      |> expect(:load_stream_checkpoint, fn "bot", _connection -> {:ok, checkpoint} end)

      serve_script(context, [])

      stream = start_stream(context, retry: reconnect_delay)
      # A monitor of a process that is gone already gets its DOWN at once.
      monitor = Process.monitor(stream)

      assert_receive {:request, first_headers}, @network_wait
      assert {"last-event-id", checkpoint} in first_headers
      finish(context)
      refute_received {:DOWN, ^monitor, :process, ^stream, _reason}
    end

    # A restart then resumes after the last message the stream dealt with,
    # whatever happens after: a crash between a handler's effect and its
    # save replays that one stream message only.
    test "saves its position after each stream message, before it handles the next", context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000001501")
      second = roster_changed("0193f1a2-0000-7000-8000-000000001502")
      test_process = self()

      expected_order = [
        {:handled, first},
        {:saved, "7421-1"},
        {:handled, second},
        {:saved, "7421-2"}
      ]

      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _connection ->
        send(test_process, {:saved, position})
        :ok
      end)

      serve_script(context, [
        {:last,
         [
           message("7421-1", roster_changed_json(first.id)),
           message("7421-2", roster_changed_json(second.id))
         ]}
      ])

      start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert checkpoint_order(length(expected_order)) == expected_order
      finish(context)
    end

    # Whatever happened to a message, once it is dealt with its position
    # moves, and so does the checkpoint: a restart does not read it again.
    for {label, chunks} <- [
          {"a message with an id and no data", ["id: 7421-21\n\n"]},
          {"a domain event of a type it does not know",
           [
             "id: 7421-21\ndata: " <>
               ~s({"type":"GuestTeleported","id":"0193f1a2-0000-7000-8000-000000001701",) <>
               ~s("occurred_at":"2026-12-01T18:30:00Z","data":{}}\n\n)
           ]},
          {"a message whose data is not an envelope", ["id: 7421-21\ndata: {not json\n\n"]},
          {"a domain event it skips as already handled",
           [
             "id: 7421-20\ndata: " <>
               roster_changed_json("0193f1a2-0000-7000-8000-000000001702") <> "\n\n",
             "id: 7421-21\ndata: " <>
               roster_changed_json("0193f1a2-0000-7000-8000-000000001702") <> "\n\n"
           ]}
        ] do
      test "saves its position after #{label}", context do
        expected_position = "7421-21"
        test_process = self()

        stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
          send(test_process, {:saved, position})
          :ok
        end)

        serve_script(context, [{:last, unquote(chunks)}])

        start_stream(context, [])

        assert_receive {:saved, ^expected_position}, @network_wait
        finish(context)
      end
    end

    # A failed handler is logged and not retried: its stream message is dealt
    # with, so a restart does not hand it on again either.
    test "saves its position after a domain event whose handler failed", context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000002401")
      position = "7421-81"
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", saved, _conn ->
        send(test_process, {:saved, saved})
        :ok
      end)

      stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> raise "the handler broke" end)
      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

      start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {:saved, ^position}, @network_wait
      finish(context)
    end

    # SSE keeps the last ID for a message without one: the position does
    # not move, so there is nothing to save.
    test "saves nothing after a stream message without an id", context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000001801")
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      expect_handled(Bot.DomainEventHandlerMock)
      serve_script(context, [{:last, ["data: #{roster_changed_json(event.id)}\n\n"]}])

      stream = start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {:handled, Bot.DomainEventHandlerMock, ^event}, @network_wait
      finish(context)
      _state = :sys.get_state(stream)
      refute_received {:saved, _position}
    end

    # The server away for a moment must not stop the stream: the position
    # stays in memory, and the next save carries a newer one.
    test "goes on streaming from its position in memory when a save fails", context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000001901")
      second = roster_changed("0193f1a2-0000-7000-8000-000000001902")
      last_position = "7421-32"
      reconnect_delay = 10
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", _position, _conn ->
        {:error, :unreachable}
      end)

      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      serve_script(context, [
        {:end,
         [
           message("7421-31", roster_changed_json(first.id)),
           message(last_position, roster_changed_json(second.id))
         ]}
      ])

      stream =
        start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

      monitor = Process.monitor(stream)

      assert_receive {:request, _first_headers}, @network_wait
      assert_receive {:request, second_headers}, @network_wait
      assert {"last-event-id", last_position} in second_headers
      finish(context)
      assert handled_events() == [first, second]
      refute_received {:DOWN, ^monitor, :process, ^stream, _reason}
    end

    # With no next message to carry a newer position, a stream gone quiet
    # would keep its checkpoint behind for as long as it stays quiet.
    test "tries an unsaved position again after the checkpoint retry delay", context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000002001")
      position = "7421-41"
      checkpoint_retry = 50
      test_process = self()

      Bot.StreamCheckpointsMock
      |> expect(:save_stream_checkpoint, fn "bot", ^position, _conn ->
        send(test_process, {:save_failed, position})
        {:error, :unreachable}
      end)
      |> expect(:save_stream_checkpoint, fn "bot", ^position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

      start_stream(context, checkpoint_retry: checkpoint_retry)

      assert_receive {:save_failed, ^position}, @network_wait
      assert_receive {:saved, ^position}, @network_wait
      finish(context)
    end

    # Every failed save would otherwise arm a timer of its own, and a burst
    # of failures would turn into a burst of retries.
    test "tries an unsaved position again once, however many saves failed before", context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000002101")
      second = roster_changed("0193f1a2-0000-7000-8000-000000002102")
      last_position = "7421-52"
      checkpoint_retry = 50
      # Several retry delays: a second timer would have fired by then.
      quiet_time = 300
      test_process = self()

      Bot.StreamCheckpointsMock
      |> expect(:save_stream_checkpoint, 2, fn "bot", _position, _conn ->
        {:error, :unreachable}
      end)
      |> stub(:save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      serve_script(context, [
        {:last,
         [
           message("7421-51", roster_changed_json(first.id)),
           message(last_position, roster_changed_json(second.id))
         ]}
      ])

      start_stream(context, checkpoint_retry: checkpoint_retry)

      assert_receive {:saved, ^last_position}, @network_wait
      refute_receive {:saved, _position}, quiet_time
      finish(context)
    end

    # The server refused the position (one of another database, a consumer
    # that is not the bot's, a malformed one, or a path it does not serve):
    # it would refuse it again, so a retry would only log the same error
    # every retry delay. The next message's save still tries the newer
    # position. The state is read because what is checked is that no retry
    # waits. The client returns a status the operation lists as
    # {:error_response, status}, any other as {:unexpected_status, status}.
    for {label, reason} <- [
          {"400", {:error_response, 400}},
          {"403", {:error_response, 403}},
          {"422", {:error_response, 422}},
          {"404, which the operation does not list", {:unexpected_status, 404}}
        ] do
      test "does not try again a position the server refused with #{label}", context do
        event = roster_changed("0193f1a2-0000-7000-8000-000000002151")
        position = "7421-56"
        refusal = unquote(Macro.escape(reason))
        test_process = self()

        expect(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", ^position, _conn ->
          send(test_process, {:save_refused, position})
          {:error, refusal}
        end)

        serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

        stream = start_stream(context, [])

        assert_receive {:save_refused, ^position}, @network_wait
        finish(context)
        assert %DomainEventStream{checkpoint_timer: nil} = :sys.get_state(stream)
      end
    end

    # A save that failed for a moment armed a retry, then the next
    # message's position was refused: neither the retry nor the stop may
    # send the refused position again, since it would be refused again.
    test "sends a refused position neither on the retry an earlier failure armed nor on its stop",
         context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000002171")
      second = roster_changed("0193f1a2-0000-7000-8000-000000002172")
      refused_position = "7421-59"
      test_process = self()

      Bot.StreamCheckpointsMock
      |> expect(:save_stream_checkpoint, fn "bot", "7421-58", _conn ->
        {:error, {:error_response, 503}}
      end)
      |> expect(:save_stream_checkpoint, fn "bot", ^refused_position, _conn ->
        send(test_process, :save_refused)
        {:error, {:error_response, 400}}
      end)
      |> stub(:save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved_again, position})
        :ok
      end)

      serve_script(context, [
        {:last,
         [
           message("7421-58", roster_changed_json(first.id)),
           message(refused_position, roster_changed_json(second.id))
         ]}
      ])

      stream = start_stream(context, [])

      assert_receive :save_refused, @network_wait
      finish(context)
      assert %DomainEventStream{checkpoint_timer: nil} = :sys.get_state(stream)
      :ok = stop_supervised!(DomainEventStream)
      refute_received {:saved_again, _position}
    end

    # The server away, failing for a moment or asking to try later may
    # take the same position once it is back, so a retry waits for it, and
    # the stop at the end of the test saves it.
    for {label, reason} <- [
          {"it did not answer in time", :timeout},
          {"it answered with a 5xx it lists", {:error_response, 503}},
          {"it answered with a 5xx it does not list", {:unexpected_status, 502}},
          {"it timed the request out with 408", {:unexpected_status, 408}},
          {"it limited the rate with 429", {:unexpected_status, 429}}
        ] do
      test "waits to try an unsaved position again when #{label}", context do
        event = roster_changed("0193f1a2-0000-7000-8000-000000002161")
        position = "7421-57"
        failure = unquote(Macro.escape(reason))
        test_process = self()

        Bot.StreamCheckpointsMock
        |> expect(:save_stream_checkpoint, fn "bot", ^position, _conn ->
          send(test_process, {:save_failed, position})
          {:error, failure}
        end)
        |> expect(:save_stream_checkpoint, fn "bot", ^position, _conn ->
          send(test_process, {:saved_on_stop, position})
          :ok
        end)

        serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

        stream = start_stream(context, [])

        assert_receive {:save_failed, ^position}, @network_wait
        finish(context)
        assert %DomainEventStream{checkpoint_timer: {_token, _timer}} = :sys.get_state(stream)
        :ok = stop_supervised!(DomainEventStream)
        assert_received {:saved_on_stop, ^position}
      end
    end

    # A deploy stops the bot (the supervisor shuts the stream down) right
    # after a failed save: the stream saves on its way out, so the new
    # container resumes where this one stopped.
    test "saves an unsaved position when it is shut down", context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000002201")
      position = "7421-61"
      test_process = self()

      Bot.StreamCheckpointsMock
      |> expect(:save_stream_checkpoint, fn "bot", ^position, _conn ->
        send(test_process, {:save_failed, position})
        {:error, :unreachable}
      end)
      |> expect(:save_stream_checkpoint, fn "bot", ^position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

      start_stream(context, [])

      assert_receive {:save_failed, ^position}, @network_wait
      finish(context)
      :ok = stop_supervised!(DomainEventStream)
      assert_received {:saved, ^position}
    end

    # The server may have parked the stream message it crashed on and saved
    # the checkpoint at it: saving an older unsaved position on the way out
    # would send the restart back before it, to crash and park it again.
    test "saves no unsaved position when it crashes on a stream message", context do
      unsaved = roster_changed("0193f1a2-0000-7000-8000-000000002211")
      unsaved_position = "7421-62"
      crashing = roster_changed("0193f1a2-0000-7000-8000-000000002212")
      crashing_position = "7421-63"
      test_process = self()
      :ok = CrashingDispatcher.crash_on([crashing.id])

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:save_tried, position})
        {:error, :unreachable}
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
        {:ok, %{crashes: 3, parked: true}}
      end)

      serve_script(context, [
        {:last,
         [
           message(unsaved_position, roster_changed_json(unsaved.id)),
           message(crashing_position, roster_changed_json(crashing.id))
         ]}
      ])

      stream = start_temporary_stream(context, dispatcher: CrashingDispatcher)
      monitor = Process.monitor(stream)

      assert_receive {:DOWN, ^monitor, :process, ^stream, {%RuntimeError{}, _stack}},
                     @network_wait

      assert_received {:save_tried, ^unsaved_position}
      refute_received {:save_tried, ^unsaved_position}
    end

    # The stream refused the position: a restart before the next save would
    # load it again, and be refused again.
    test "clears its checkpoint once the server refuses its position with 400", context do
      checkpoint = "18446744073709551615-1"
      reconnect_delay = 10
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn "bot", _conn ->
        {:ok, checkpoint}
      end)

      expect(Bot.StreamCheckpointsMock, :reset_stream_checkpoint, fn "bot", _conn ->
        send(test_process, :reset)
        :ok
      end)

      serve_script(context, [{:status, 400}])

      start_stream(context, retry: reconnect_delay)

      assert_receive :reset, @network_wait
      assert_receive {:request, _refused_headers}, @network_wait
      assert_receive {:request, from_the_start_headers}, @network_wait
      refute List.keymember?(from_the_start_headers, "last-event-id", 0)
      finish(context)
    end

    # The next save overwrites the checkpoint anyway, and a restart would
    # get the same 400 and clear it again: a loop of resets buys nothing.
    test "does not try a failed reset of its checkpoint again", context do
      checkpoint = "18446744073709551615-1"
      reconnect_delay = 10
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn "bot", _conn ->
        {:ok, checkpoint}
      end)

      stub(Bot.StreamCheckpointsMock, :reset_stream_checkpoint, fn "bot", _conn ->
        send(test_process, :reset_failed)
        {:error, :unreachable}
      end)

      serve_script(context, [{:status, 400}, {:end, []}])

      start_stream(context, retry: reconnect_delay)

      assert_receive {:request, _refused_headers}, @network_wait
      assert_receive {:request, _from_the_start_headers}, @network_wait
      assert_receive {:request, _again_headers}, @network_wait
      finish(context)
      assert_received :reset_failed
      refute_received :reset_failed
    end

    # A redeploy restarts the stream process. Against a server that keeps the
    # checkpoint and serves what is past Last-Event-ID, as the real one does,
    # the new process resumes after the last stream message the old one handled,
    # and no handler sees a stream message at or below it again.
    test "resumes after the stream messages it handled before a restart, handing none of them on again",
         context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000002301")
      second = roster_changed("0193f1a2-0000-7000-8000-000000002302")
      third = roster_changed("0193f1a2-0000-7000-8000-000000002303")
      handled_up_to = "7421-72"
      test_process = self()
      server = start_fake_server(context, [{"7421-71", first}, {handled_up_to, second}])
      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      options = [
        handlers: [Bot.DomainEventHandlerMock],
        checkpoints: ServerClient,
        server_call_timeout: @answer_timeout_ms
      ]

      start_stream(context, options)
      assert_receive {:checkpoint_saved, ^handled_up_to}, @network_wait
      assert_receive {:stream_served, nil}, @network_wait
      :ok = stop_supervised!(DomainEventStream)
      Agent.update(server, &%{&1 | events: &1.events ++ [{"7421-73", third}]})
      start_stream(context, options)

      assert_receive {:stream_requested, ^handled_up_to}, @network_wait
      assert_receive {:handled, ^third}, @network_wait
      assert_receive {:stream_served, ^handled_up_to}, @network_wait
      assert handled_events() == [first, second]
      refute_received {:handled, _event}
    end

    # The position in memory is newer than the checkpoint whenever a save
    # failed: a reconnect resumes from memory, as it always did.
    test "loads its checkpoint once, not on every reconnect", context do
      reconnect_delay = 10
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn "bot", _connection ->
        send(test_process, :loaded)
        {:ok, nil}
      end)

      serve_script(context, [{:end, []}])

      start_stream(context, retry: reconnect_delay)

      assert_receive {:request, _first_headers}, @network_wait
      assert_receive {:request, _second_headers}, @network_wait
      finish(context)
      assert_received :loaded
      refute_received :loaded
    end
  end

  describe "the Event version of a domain event" do
    # Its successors already ran: skipping it would lose its effect, so it
    # is handled, and the log says it came late, for whoever looks into an
    # effect that went wrong.
    test "dispatches a domain event at or below the last Event version dispatched for its Event, warning that it is late",
         context do
      later = roster_changed("0193f1a2-0000-7000-8000-000000003101", 5)
      late = roster_changed("0193f1a2-0000-7000-8000-000000003102", 4)
      late_position = "7431-2"
      expect_handled(Bot.DomainEventHandlerMock, 2)

      expected_warning =
        "[warning] Dispatched the domain event #{late.id} (RosterChanged, position " <>
          "#{late_position}) late: it carries Event version 4 of Event #{late.event_id}, " <>
          "which this bot dispatched up to version 5 already"

      serve_script(context, [
        {:last,
         [
           message("7431-1", roster_changed_json(later.id, later.event_version)),
           message(late_position, roster_changed_json(late.id, late.event_version))
         ]}
      ])

      log =
        capture_log(fn ->
          start_stream(context, handlers: [Bot.DomainEventHandlerMock])
          assert_receive {:handled, Bot.DomainEventHandlerMock, ^later}, @network_wait
          assert_receive {:handled, Bot.DomainEventHandlerMock, ^late}, @network_wait
        end)

      assert log =~ expected_warning
      finish(context)
    end

    @tag :capture_log
    test "emits a telemetry event for a late domain event, naming its Event, both versions and the stream message",
         context do
      late_event = [:bot, :domain_event_stream, :late]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [late_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      later = roster_changed("0193f1a2-0000-7000-8000-000000003111", 5)
      late = roster_changed("0193f1a2-0000-7000-8000-000000003112", 5)
      late_position = "7431-12"
      stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> :ok end)

      expected_metadata = %{
        consumer: "bot",
        event_id: late.event_id,
        event_version: 5,
        last_version: 5,
        type: "RosterChanged",
        envelope_id: late.id,
        position: late_position
      }

      serve_script(context, [
        {:last,
         [
           message("7431-11", roster_changed_json(later.id, later.event_version)),
           message(late_position, roster_changed_json(late.id, late.event_version))
         ]}
      ])

      start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {^late_event, ^telemetry_ref, %{count: 1}, ^expected_metadata},
                     @network_wait

      finish(context)
    end

    # Expected whenever the server held back, parked or handled before a
    # restart the versions between: dispatched, logged at debug only.
    test "dispatches a domain event past the next Event version expected for its Event, logging the gap at debug",
         context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000003121", 1)
      after_gap = roster_changed("0193f1a2-0000-7000-8000-000000003122", 4)
      gap_position = "7431-22"
      expect_handled(Bot.DomainEventHandlerMock, 2)

      expected_line =
        "[debug] Dispatched the domain event #{after_gap.id} (RosterChanged, position " <>
          "#{gap_position}) after a gap: it carries Event version 4 of Event " <>
          "#{after_gap.event_id}, past version 2, the next after the last this bot dispatched"

      serve_script(context, [
        {:last,
         [
           message("7431-21", roster_changed_json(first.id, first.event_version)),
           message(gap_position, roster_changed_json(after_gap.id, after_gap.event_version))
         ]}
      ])

      log =
        capture_log([level: :debug], fn ->
          start_stream(context, handlers: [Bot.DomainEventHandlerMock])
          assert_receive {:handled, Bot.DomainEventHandlerMock, ^first}, @network_wait
          assert_receive {:handled, Bot.DomainEventHandlerMock, ^after_gap}, @network_wait
        end)

      assert log =~ expected_line
      finish(context)
    end

    # The server replays a frozen Event's head and the stream messages
    # behind it in the Event's order: what a replay dispatched counts as
    # dispatched for its Event, as a live stream message does.
    test "takes the Event version of a replayed domain event as dispatched for its Event",
         context do
      replayed = roster_changed("0193f1a2-0000-7000-8000-000000003131", 5)
      late = roster_changed("0193f1a2-0000-7000-8000-000000003132", 4)
      expect_handled(Bot.DomainEventHandlerMock, 2)

      stub(Bot.ParkedStreamMessagesMock, :report_replay, fn _c, _p, _r, _outcome, _conn -> :ok end)

      expected_warning = "carries Event version 4 of Event #{late.event_id}, which this bot"

      serve_script(context, [
        {:last,
         [
           replay("7431-31", roster_changed_json(replayed.id, replayed.event_version)),
           message("7431-32", roster_changed_json(late.id, late.event_version))
         ]}
      ])

      log =
        capture_log(fn ->
          start_stream(context, handlers: [Bot.DomainEventHandlerMock])
          assert_receive {:handled, Bot.DomainEventHandlerMock, ^replayed}, @network_wait
          assert_receive {:handled, Bot.DomainEventHandlerMock, ^late}, @network_wait
        end)

      assert log =~ expected_warning
      finish(context)
    end

    # A later critical handler reads the order the Event changed in from
    # the envelope it gets.
    test "hands the handlers the envelope with its Event version as the server sent it",
         context do
      event_version = 7
      event = roster_changed("0193f1a2-0000-7000-8000-000000003141", event_version)
      expect_handled(Bot.DomainEventHandlerMock)

      serve_script(context, [
        {:last, [message("7431-41", roster_changed_json(event.id, event_version))]}
      ])

      start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {:handled, Bot.DomainEventHandlerMock, %{event_version: ^event_version}},
                     @network_wait

      finish(context)
    end
  end

  describe "a replay of a parked stream message" do
    # Out of the stream's order: a Janus admin asked for it, so the
    # remembered envelope IDs do not skip it, and the position stays.
    test "dispatches it to the handlers, keeps its position and saves no checkpoint, and reports it handled",
         context do
      parked = roster_changed("0193f1a2-0000-7000-8000-000000003501")
      parked_position = "7421-1"
      test_process = self()
      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_replay, fn "bot", position, 1, outcome, _conn ->
        send(test_process, {:replay_reported, position, outcome})
        :ok
      end)

      serve_script(context, [{:last, [replay(parked_position, roster_changed_json(parked.id))]}])

      stream = start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {:replay_reported, ^parked_position, :handled}, @network_wait
      assert_received {:handled, ^parked}
      refute_received {:saved, _position}
      assert :sys.get_state(stream).position == nil
      finish(context)
    end

    # The retry of a frozen Event's head is a replay: its one-time effect
    # is still missing while a critical handler fails, so the server keeps
    # the Event frozen and retries it later.
    test "reports it failed, naming the critical handler, when a critical handler failed on it",
         context do
      parked = roster_changed("0193f1a2-0000-7000-8000-000000003511")
      parked_position = "7421-2"
      test_process = self()
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)
      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn _event -> {:error, :refused} end)

      stub(Bot.ParkedStreamMessagesMock, :report_replay, fn "bot", position, 1, outcome, _conn ->
        send(test_process, {:replay_reported, position, outcome})
        :ok
      end)

      serve_script(context, [{:last, [replay(parked_position, roster_changed_json(parked.id))]}])

      _stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive {:replay_reported, ^parked_position, {:failed, error}}, @network_wait
      finish(context)
      assert error =~ "The domain event handler Bot.CriticalDomainEventHandlerMock failed"
    end
  end

  describe "a critical failure on a domain event about an Event" do
    # The critical handler's one-time effect is missing: the server
    # freezes the Event, holding back this stream message and every later
    # one about it, and saves the checkpoint at it, so the stream moves its
    # position without saving it again.
    test "asks the server to freeze the Event with the error, and moves its position without saving it",
         context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000004501")
      position = "7421-45"
      test_process = self()
      gathering_id = event.event_id
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)
      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn _event -> {:error, :refused} end)

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      expect(Bot.FrozenEventsMock, :freeze_event, fn "bot", ^position, ^gathering_id, error, _c ->
        send(test_process, {:frozen, error})
        :ok
      end)

      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

      stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive {:frozen, error}, @network_wait
      finish(context)
      assert error =~ "The domain event handler Bot.CriticalDomainEventHandlerMock failed"
      refute_received {:saved, _position}
      assert :sys.get_state(stream).position == position
    end

    # The handlers log why they failed; only the stream knows the server
    # froze the Event, and an operator reading the bot's log learns it
    # here.
    test "warns that the server froze the Event, retries it and holds back its later stream messages",
         context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000004502")
      position = "7421-46"

      expected_line =
        "The server froze Event #{event.event_id} at position #{position} (RosterChanged, " <>
          "envelope ID #{event.id}): a critical handler failed on it. The server retries it " <>
          "with a growing delay, and holds back the Event's later stream messages until then."

      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)
      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn _event -> {:error, :refused} end)
      stub(Bot.FrozenEventsMock, :freeze_event, fn "bot", _position, _id, _error, _c -> :ok end)

      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])
      LogForwarder.forward_to_self()

      _stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive {:log, :warning, ^expected_line}, @network_wait
      finish(context)
    end

    # The Event's later stream messages wait behind the one that failed,
    # in order: the stream asks the server to hold each back and hands it
    # to no handler, and the server saves the checkpoint at it.
    test "holds back a later stream message about the frozen Event, handing it to no handler",
         context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000004511")
      later = roster_changed("0193f1a2-0000-7000-8000-000000004512")
      later_position = "7421-52"
      gathering_id = later.event_id
      test_process = self()
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)

      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn event ->
        send(test_process, {:handled, event})
        {:error, :refused}
      end)

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      stub(Bot.FrozenEventsMock, :freeze_event, fn "bot", _position, _id, _error, _c -> :ok end)

      expect(Bot.FrozenEventsMock, :hold_stream_message, fn "bot",
                                                            ^later_position,
                                                            ^gathering_id,
                                                            _c ->
        send(test_process, :held)
        {:ok, :held}
      end)

      serve_script(context, [
        {:last,
         [
           message("7421-51", roster_changed_json(first.id)),
           message(later_position, roster_changed_json(later.id))
         ]}
      ])

      stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive :held, @network_wait
      finish(context)
      refute_received {:handled, ^later}
      refute_received {:saved, _position}
      assert :sys.get_state(stream).position == later_position
    end

    # The Event resumed since the stream learnt it was frozen: the stream
    # forgets it was, and handles the stream message as any other.
    test "handles a later stream message as any other once the server answers the Event is not frozen",
         context do
      first = roster_changed("0193f1a2-0000-7000-8000-000000004521")
      later = roster_changed("0193f1a2-0000-7000-8000-000000004522")
      later_position = "7421-62"
      test_process = self()
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)

      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn
        ^first -> {:error, :refused}
        event -> report_handled(event, test_process)
      end)

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      stub(Bot.FrozenEventsMock, :freeze_event, fn "bot", _position, _id, _error, _c -> :ok end)

      stub(Bot.FrozenEventsMock, :hold_stream_message, fn "bot", _position, _id, _c ->
        {:ok, :not_frozen}
      end)

      serve_script(context, [
        {:last,
         [
           message("7421-61", roster_changed_json(first.id)),
           message(later_position, roster_changed_json(later.id))
         ]}
      ])

      stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive {:saved, ^later_position}, @network_wait
      finish(context)
      assert_received {:handled, ^later}
      assert :sys.get_state(stream).frozen == MapSet.new()
    end

    # The stream message must never be moved past without the server
    # having recorded it: a failed freeze is a crash on that stream
    # message, reported, counted and, at the third, parked, as any other.
    test "crashes on the stream message, reporting the crash, when the server could not freeze the Event",
         context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000004531")
      position = "7421-63"
      test_process = self()
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)
      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn _event -> {:error, :refused} end)

      stub(Bot.FrozenEventsMock, :freeze_event, fn "bot", _position, _id, _error, _c ->
        {:error, :unreachable}
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn "bot", position, error, _c ->
        send(test_process, {:reported, position, error})
        {:ok, %{crashes: 1, parked: false}}
      end)

      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

      stream =
        start_temporary_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      monitor = Process.monitor(stream)

      assert_receive {:reported, ^position, error}, @network_wait

      assert_receive {:DOWN, ^monitor, :process, ^stream, {%RuntimeError{}, _stack}},
                     @network_wait

      # The port logged why the server did not freeze it; the crash names
      # where, without its message, as every crash report does.
      assert error =~ "Bot.Discord.Infrastructure.DomainEventStream.freeze/"
    end

    # Its organizers see on its status card that its updates are paused:
    # the redraw goes through the status card edits, as a roster change's
    # does, so it converges with the other redraws.
    test "asks the status card edits to redraw the frozen Event's status card", context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000004541")
      position = "7421-64"
      gathering_id = event.event_id
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)
      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn _event -> {:error, :refused} end)
      stub(Bot.FrozenEventsMock, :freeze_event, fn "bot", _position, _id, _error, _c -> :ok end)

      serve_script(context, [{:last, [message(position, roster_changed_json(event.id))]}])

      _stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive {:"$gen_cast", {:mark, ^gathering_id, :draw}}, @network_wait
      finish(context)
    end
  end

  describe "a stream message of a frozen Event" do
    # The log says where each stream message of a frozen Event went, so a
    # gap in what the handlers logged reads as held back, not lost.
    test "is logged at info as held back behind the Event's head", context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000004602")
      position = "7421-72"

      expected_line =
        "Held back the stream message at position #{position} (RosterChanged, envelope ID " <>
          "#{event.id}) of frozen Event #{event.event_id}: the server hands it on once the " <>
          "Event's earlier stream messages are handled."

      stub(Bot.FrozenEventsMock, :hold_stream_message, fn "bot", _position, _id, _c ->
        {:ok, :held}
      end)

      serve_script(context, [
        {:last, ["event: held\n" <> message(position, roster_changed_json(event.id))]}
      ])

      LogForwarder.forward_to_self()

      _stream = start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {:log, :info, ^expected_line}, @network_wait
      finish(context)
    end
  end

  describe "an event: held message" do
    # The server marks the stream messages of an Event frozen for the bot,
    # which a restarted or an overlapping bot does not know is frozen.
    test "holds back the stream message, handing it to no handler, and keeps the Event as frozen",
         context do
      event = roster_changed("0193f1a2-0000-7000-8000-000000004601")
      position = "7421-71"
      gathering_id = event.event_id
      test_process = self()
      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      expect(Bot.FrozenEventsMock, :hold_stream_message, fn "bot", ^position, ^gathering_id, _c ->
        send(test_process, :held)
        {:ok, :held}
      end)

      serve_script(context, [
        {:last, ["event: held\n" <> message(position, roster_changed_json(event.id))]}
      ])

      stream = start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive :held, @network_wait
      finish(context)
      refute_received {:handled, _event}
      refute_received {:saved, _position}

      assert {:sys.get_state(stream).position, :sys.get_state(stream).frozen} ==
               {position, MapSet.new([gathering_id])}
    end
  end

  describe "an event: resumed message" do
    # Every stream message held back for the Event was handled or
    # dismissed: the stream has its status card redrawn, which nothing
    # else would do. It moves no position, and keeps the Event in its
    # memory of frozen Events, which the next hold's not_frozen corrects.
    test "has the Event's status card redrawn, moving no position and keeping the Event as frozen",
         context do
      held = roster_changed("0193f1a2-0000-7000-8000-000000004701")
      held_position = "7421-81"
      gathering_id = held.event_id
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", position, _conn ->
        send(test_process, {:saved, position})
        :ok
      end)

      stub(Bot.FrozenEventsMock, :hold_stream_message, fn "bot", _position, _id, _c ->
        {:ok, :held}
      end)

      serve_script(context, [
        {:last,
         [
           "event: held\n" <> message(held_position, roster_changed_json(held.id)),
           "event: resumed\ndata: " <> JSON.encode!(%{"event_id" => gathering_id}) <> "\n\n"
         ]}
      ])

      stream = start_stream(context, [])

      assert_receive {:"$gen_cast", {:mark, ^gathering_id, :draw}}, @network_wait
      finish(context)
      refute_received {:saved, _position}

      assert {:sys.get_state(stream).position, :sys.get_state(stream).frozen} ==
               {held_position, MapSet.new([gathering_id])}
    end

    # The notice does not say which freeze it ends: during a catch-up the
    # server can claim the notice of an earlier freeze while the stream
    # froze the Event again. The stream keeps holding the Event back, and
    # the server's not_frozen answers a hold of an Event that did resume.
    test "keeps holding back the Event's next stream message after a resume notice that follows a new freeze of it",
         context do
      failed = roster_changed("0193f1a2-0000-7000-8000-000000004711")
      next = roster_changed("0193f1a2-0000-7000-8000-000000004712")
      next_position = "7421-92"
      gathering_id = next.event_id
      test_process = self()
      stub(Bot.CriticalDomainEventHandlerMock, :critical?, fn -> true end)

      stub(Bot.CriticalDomainEventHandlerMock, :handle_event, fn event ->
        send(test_process, {:handled, event})
        {:error, :refused}
      end)

      stub(Bot.FrozenEventsMock, :freeze_event, fn "bot", _position, _id, _error, _c -> :ok end)

      expect(Bot.FrozenEventsMock, :hold_stream_message, fn "bot",
                                                            ^next_position,
                                                            ^gathering_id,
                                                            _c ->
        send(test_process, :held)
        {:ok, :held}
      end)

      serve_script(context, [
        {:last,
         [
           message("7421-91", roster_changed_json(failed.id)),
           "event: resumed\ndata: " <> JSON.encode!(%{"event_id" => gathering_id}) <> "\n\n",
           message(next_position, roster_changed_json(next.id))
         ]}
      ])

      _stream = start_stream(context, handlers: [Bot.CriticalDomainEventHandlerMock])

      assert_receive :held, @network_wait
      finish(context)
      refute_received {:handled, ^next}
    end
  end

  describe "a message of an SSE event type it does not know" do
    # A later server may send another kind of message: the bot skips it,
    # as it skips a domain event type it does not know, and goes on.
    test "skips it with a warning and handles the next stream message", context do
      next = roster_changed("0193f1a2-0000-7000-8000-000000003901")
      test_process = self()
      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      serve_script(context, [
        {:last,
         [
           "event: rehearsal\ndata: {}\n\n",
           message("7421-1", roster_changed_json(next.id))
         ]}
      ])

      log =
        capture_log(fn ->
          start_stream(context, handlers: [Bot.DomainEventHandlerMock])
          assert_receive {:handled, ^next}, @network_wait
          finish(context)
        end)

      assert log =~
               "[warning] Skipped a message of the domain event stream whose event is " <>
                 "rehearsal, which this bot does not know."
    end
  end

  describe "a replay with no data" do
    # The server always sends a replay's position and envelope: one without
    # is a server bug, not an SSE event type this bot does not know.
    test "is skipped with a warning that the server sent a replay with no data", context do
      next = roster_changed("0193f1a2-0000-7000-8000-000000003921")
      test_process = self()
      stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

      expected_line =
        "[warning] Skipped a replay message of the domain event stream: the server sent a " <>
          "replay with no data."

      serve_script(context, [
        {:last,
         ["event: replay\nid: 7421-1\n\n", message("7421-2", roster_changed_json(next.id))]}
      ])

      log =
        capture_log(fn ->
          start_stream(context, handlers: [Bot.DomainEventHandlerMock])
          assert_receive {:handled, ^next}, @network_wait
          finish(context)
        end)

      assert log =~ expected_line
    end
  end

  describe "a message of the default SSE event type" do
    # Under SSE an empty `event` field, or `event: message`, names the
    # default message: a stream message like any other.
    for {label, event_line} <- [
          {"an empty event field", "event:\n"},
          {"the event message", "event: message\n"}
        ] do
      test "hands a stream message with #{label} to the handlers and moves its position",
           context do
        event = roster_changed("0193f1a2-0000-7000-8000-000000003911")
        position = "7421-1"
        test_process = self()
        stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

        serve_script(context, [
          {:last, [unquote(event_line) <> message(position, roster_changed_json(event.id))]}
        ])

        stream = start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, ^event}, @network_wait
        finish(context)
        assert :sys.get_state(stream).position == position
      end
    end
  end

  describe "a replay the bot cannot decode" do
    # Not handled: the record opens again, with why, for a Janus admin to
    # replay once the bot knows the type, or to dismiss.
    for {label, envelope_json, expected_error} <- [
          {"of a type it does not know",
           ~s({"type":"GuestTeleported","id":"0193f1a2-0000-7000-8000-000000003601",) <>
             ~s("occurred_at":"2026-12-01T18:30:00Z","data":{}}),
           "the replay is of type GuestTeleported, which this bot does not know yet"},
          {"that is not a DomainEvent envelope", ~s({"type":"RosterChanged"}),
           "the replay is not a DomainEvent envelope: invalid_body at"}
        ] do
      test "reports a replay #{label} failed, with why", context do
        parked_position = "7421-1"
        test_process = self()

        stub(Bot.ParkedStreamMessagesMock, :report_replay, fn "bot",
                                                              position,
                                                              1,
                                                              outcome,
                                                              _conn ->
          send(test_process, {:replay_reported, position, outcome})
          :ok
        end)

        serve_script(context, [{:last, [replay(parked_position, unquote(envelope_json))]}])

        _stream = start_stream(context, [])

        assert_receive {:replay_reported, ^parked_position, {:failed, error}}, @network_wait
        assert error =~ unquote(expected_error)
        finish(context)
      end
    end
  end

  describe "a replay that crashes" do
    # A replay is out of the stream's order: a crash in it is no stream
    # message's to count, and must not take the stream down.
    test "reports it failed with the crash formatted without arguments, and keeps the stream up",
         context do
      parked = roster_changed("0193f1a2-0000-7000-8000-000000003701")
      parked_position = "7421-1"
      test_process = self()
      :ok = CrashingDispatcher.crash_on([parked.id])

      stub(Bot.ParkedStreamMessagesMock, :report_replay, fn "bot", position, 1, outcome, _conn ->
        send(test_process, {:replay_reported, position, outcome})
        :ok
      end)

      serve_script(context, [{:last, [replay(parked_position, roster_changed_json(parked.id))]}])

      stream = start_temporary_stream(context, dispatcher: CrashingDispatcher)
      monitor = Process.monitor(stream)

      assert_receive {:replay_reported, ^parked_position, {:failed, error}}, @network_wait
      assert error =~ ~r/\A\*\* \(RuntimeError\)\n/
      refute error =~ parked.id
      finish(context)
      refute_received {:DOWN, ^monitor, :process, ^stream, _reason}
    end
  end

  describe "a crash on a stream message" do
    # The server sends an id with every message; without one there is no
    # position for the server to count the crash at, and it goes on as
    # before.
    test "reports no crash on a message without an id, and crashes with it", context do
      envelope_id = "0193f1a2-0000-7000-8000-000000003801"
      test_process = self()
      :ok = CrashingDispatcher.crash_on([envelope_id])

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
        send(test_process, :reported)
        {:ok, %{crashes: 1, parked: false}}
      end)

      serve_script(context, [{:last, ["data: #{roster_changed_json(envelope_id)}\n\n"]}])

      stream = start_temporary_stream(context, dispatcher: CrashingDispatcher)
      monitor = Process.monitor(stream)

      assert_receive {:DOWN, ^monitor, :process, ^stream, {%RuntimeError{}, _stack}},
                     @network_wait

      refute_received :reported
    end

    # So that the stream supervisor never sees more restarts within its
    # period than it allows, however many stream messages crash in a row.
    test "waits the crash restart delay after the report before it crashes", context do
      crashing_position = "7421-1"
      crash_restart_delay = 300
      before_the_delay = 200
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", ^crashing_position, _c ->
        raise "the checkpoint could not be saved"
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
        send(test_process, :reported)
        {:ok, %{crashes: 1, parked: false}}
      end)

      serve_script(context, [
        {:last,
         [message(crashing_position, roster_changed_json("0193f1a2-0000-7000-8000-000000003401"))]}
      ])

      stream = start_temporary_stream(context, crash_restart_delay: crash_restart_delay)
      monitor = Process.monitor(stream)
      assert_receive :reported, @network_wait

      refute_receive {:DOWN, ^monitor, :process, ^stream, _reason}, before_the_delay
      assert_receive {:DOWN, ^monitor, :process, ^stream, _reason}, @network_wait
    end

    # A server that refuses the report would refuse it again at every
    # restart, so it never parks the stream message: the restarts come at
    # once, and the stream supervisor gives up and stops the bot rather
    # than run without the server's domain events.
    for {label, refusal} <- [
          {"answers 404, being older than the bot", {:unexpected_status, 404}},
          {"refuses the report with 422", {:error_response, 422}}
        ] do
      test "crashes without the crash restart delay when the server #{label}", context do
        crashing_position = "7421-1"

        stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot",
                                                                    ^crashing_position,
                                                                    _c ->
          raise "the checkpoint could not be saved"
        end)

        stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
          {:error, unquote(Macro.escape(refusal))}
        end)

        serve_script(context, [
          {:last,
           [
             message(
               crashing_position,
               roster_changed_json("0193f1a2-0000-7000-8000-000000003411")
             )
           ]}
        ])

        stream = start_temporary_stream(context, crash_restart_delay: @never)
        monitor = Process.monitor(stream)

        assert_receive {:DOWN, ^monitor, :process, ^stream, {%RuntimeError{}, _stack}},
                       @network_wait
      end
    end

    # A report that raises is a bug in the bot's own reporting, which
    # raises again at every restart: the server never counts the crash.
    test "crashes without the crash restart delay when the report itself raises", context do
      crashing_position = "7421-1"

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", ^crashing_position, _c ->
        raise "the checkpoint could not be saved"
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _position, _e, _c ->
        raise ArgumentError, "the report crashed"
      end)

      serve_script(context, [
        {:last,
         [message(crashing_position, roster_changed_json("0193f1a2-0000-7000-8000-000000003421"))]}
      ])

      stream = start_temporary_stream(context, crash_restart_delay: @never)
      monitor = Process.monitor(stream)

      assert_receive {:DOWN, ^monitor, :process, ^stream, {%RuntimeError{}, _stack}},
                     @network_wait
    end

    # The server away, timing the report out or failing for a moment may
    # count the next crash: the restart waits, as for a crash it counted.
    for {label, failure} <- [
          {"the server did not answer in time", :timeout},
          {"the server could not be reached", :unreachable},
          {"the server answered 503", {:unexpected_status, 503}},
          {"the server timed the report out with 408", {:unexpected_status, 408}},
          {"the server limited the rate with 429", {:unexpected_status, 429}}
        ] do
      test "waits the crash restart delay when #{label}", context do
        crashing_position = "7421-1"
        crash_restart_delay = 300
        before_the_delay = 200
        test_process = self()

        stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot",
                                                                    ^crashing_position,
                                                                    _c ->
          raise "the checkpoint could not be saved"
        end)

        stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
          send(test_process, :reported)
          {:error, unquote(Macro.escape(failure))}
        end)

        serve_script(context, [
          {:last,
           [
             message(
               crashing_position,
               roster_changed_json("0193f1a2-0000-7000-8000-000000003431")
             )
           ]}
        ])

        stream = start_temporary_stream(context, crash_restart_delay: crash_restart_delay)
        monitor = Process.monitor(stream)
        assert_receive :reported, @network_wait

        refute_receive {:DOWN, ^monitor, :process, ^stream, _reason}, before_the_delay
        assert_receive {:DOWN, ^monitor, :process, ^stream, _reason}, @network_wait
      end
    end

    test "emits a telemetry event saying whether the server parked the stream message", context do
      crash_event = [:bot, :domain_event_stream, :crash]
      telemetry_ref = :telemetry_test.attach_event_handlers(self(), [crash_event])
      on_exit(fn -> :telemetry.detach(telemetry_ref) end)
      crashing_position = "7421-1"
      envelope_id = "0193f1a2-0000-7000-8000-000000003301"

      expected_metadata = %{
        consumer: "bot",
        position: crashing_position,
        envelope_id: envelope_id,
        type: "RosterChanged",
        crashes: 3,
        parked: true
      }

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", ^crashing_position, _c ->
        raise "the checkpoint could not be saved"
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
        {:ok, %{crashes: 3, parked: true}}
      end)

      serve_script(context, [
        {:last, [message(crashing_position, roster_changed_json(envelope_id))]}
      ])

      _stream = start_temporary_stream(context, [])

      assert_receive {^crash_event, ^telemetry_ref, %{count: 1}, ^expected_metadata},
                     @network_wait
    end

    for {label, report, expected_outcome} <- [
          {"the server counted it", {:ok, %{crashes: 1, parked: false}},
           "the server counted 1 crash in a row there, so the stream restarts and meets it again"},
          {"the server parked it", {:ok, %{crashes: 3, parked: true}},
           "the server counted 3 crashes in a row there and parked it: the stream moves past " <>
             "it on its restart; list, replay or dismiss it with bin/server eval on the server " <>
             ~s|('Server.Release.parked_stream_messages("bot")')|},
          {"the server could not count it", {:error, :unreachable},
           "the server could not count it, so the stream restarts and meets it again"}
        ] do
      test "logs an error naming the stream message and the crash when #{label}", context do
        crashing_position = "7421-1"
        envelope_id = "0193f1a2-0000-7000-8000-000000003201"

        expected_line =
          "[error] The domain event stream crashed on the stream message at position " <>
            "7421-1 (RosterChanged, envelope ID #{envelope_id}): " <>
            unquote(expected_outcome) <> ". ** (RuntimeError)"

        stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot",
                                                                    ^crashing_position,
                                                                    _c ->
          raise "the checkpoint could not be saved"
        end)

        stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _p, _e, _c ->
          unquote(Macro.escape(report))
        end)

        serve_script(context, [
          {:last, [message(crashing_position, roster_changed_json(envelope_id))]}
        ])

        log =
          capture_log(fn ->
            stream = start_temporary_stream(context, [])
            monitor = Process.monitor(stream)
            assert_receive {:DOWN, ^monitor, :process, ^stream, _reason}, @network_wait
          end)

        assert log =~ expected_line
      end
    end

    # The report must never raise in its place: the supervisor restarts
    # the process for the crash it had, as it did before crashes were
    # reported, and the log says why the report failed.
    test "crashes with its own crash when the report itself raises", context do
      crashing_position = "7421-1"

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", ^crashing_position, _c ->
        raise ArgumentError, "the checkpoint could not be saved"
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn _consumer, _position, _e, _c ->
        raise RuntimeError, "the report crashed"
      end)

      serve_script(context, [
        {:last,
         [message(crashing_position, roster_changed_json("0193f1a2-0000-7000-8000-000000003101"))]}
      ])

      stream = start_temporary_stream(context, [])
      monitor = Process.monitor(stream)

      assert_receive {:DOWN, ^monitor, :process, ^stream, {%ArgumentError{}, _stack}},
                     @network_wait
    end

    # A crash of the stream process itself, not of a handler: the server
    # counts it, and parks the stream message at the third in a row.
    test "reports the crash to the server with its position and the crash formatted without arguments, then crashes",
         context do
      crashing_position = "7421-1"
      test_process = self()

      stub(Bot.StreamCheckpointsMock, :save_stream_checkpoint, fn "bot", ^crashing_position, _c ->
        raise "the checkpoint could not be saved, secret-argument"
      end)

      stub(Bot.ParkedStreamMessagesMock, :report_stream_crash, fn "bot", position, error, _c ->
        send(test_process, {:reported, position, error})
        {:ok, %{crashes: 1, parked: false}}
      end)

      serve_script(context, [
        {:last,
         [message(crashing_position, roster_changed_json("0193f1a2-0000-7000-8000-000000003001"))]}
      ])

      stream = start_temporary_stream(context, [])
      monitor = Process.monitor(stream)

      assert_receive {:reported, ^crashing_position, error}, @network_wait

      assert_receive {:DOWN, ^monitor, :process, ^stream, {%RuntimeError{}, _stack}},
                     @network_wait

      assert error =~ ~r/\A\*\* \(RuntimeError\)\n/
      refute error =~ "secret-argument"
    end
  end

  test "asks the server for its domain event stream with the API token and no position on first connect",
       %{bypass: bypass} = context do
    test_process = self()

    Bypass.expect_once(
      bypass,
      "GET",
      @stream_path,
      whole(fn conn ->
        conn = conn |> as_event_stream() |> Plug.Conn.send_resp(200, "")
        send(test_process, {:request, conn.req_headers})
        conn
      end)
    )

    start_stream(context, [])

    assert_receive {:request, headers}, @network_wait
    assert {"accept", "text/event-stream"} in headers
    assert {"authorization", "Bearer #{@api_token}"} in headers
    refute List.keymember?(headers, "last-event-id", 0)
  end

  test "hands each domain event the stream delivers to the handlers",
       %{bypass: bypass} = context do
    event_id = "0193f1a2-0000-7000-8000-000000000101"
    expected_event = roster_changed(event_id)
    body = "retry: #{@never}\n\nid: 1\ndata: #{roster_changed_json(event_id)}\n\n"

    Bypass.expect_once(bypass, "GET", @stream_path, serve([body]))
    expect_handled(Bot.DomainEventHandlerMock)

    start_stream(context, handlers: [Bot.DomainEventHandlerMock])

    assert_receive {:handled, Bot.DomainEventHandlerMock, ^expected_event}, @network_wait
    assert_receive :served, @network_wait
  end

  test "resumes after the last stream message it handled with Last-Event-ID when the stream ends",
       context do
    first_id = "0193f1a2-0000-7000-8000-000000000201"
    second_id = "0193f1a2-0000-7000-8000-000000000203"
    # The server's positions are opaque tokens, which the bot sends back as
    # it got them.
    last_position = "7421-3"
    reconnect_delay = 10

    first_response =
      {:end,
       [
         message("7421-1", roster_changed_json(first_id)),
         message(last_position, roster_changed_json(second_id))
       ]}

    serve_script(context, [first_response])
    stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> :ok end)

    start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

    assert_receive {:request, first_headers}, @network_wait
    refute List.keymember?(first_headers, "last-event-id", 0)
    assert_receive {:request, second_headers}, @network_wait
    assert {"last-event-id", last_position} in second_headers
    finish(context)
  end

  # The bot handles stream messages 1 to N, the connection drops, the bot
  # reconnects, and the server delivers a domain event the bot already handled
  # (same envelope ID, another position) along with a new one.
  test "resumes after the last handled stream message and handles a domain event delivered again only once",
       context do
    first = roster_changed("0193f1a2-0000-7000-8000-000000000301")
    second = roster_changed("0193f1a2-0000-7000-8000-000000000302")
    third = roster_changed("0193f1a2-0000-7000-8000-000000000304")
    new_event = roster_changed("0193f1a2-0000-7000-8000-000000000305")
    last_handled_position = "7421-4"
    reconnect_delay = 10

    first_response =
      {:end,
       [
         message("7421-1", roster_changed_json(first.id)),
         message("7421-2", roster_changed_json(second.id)),
         message(last_handled_position, roster_changed_json(third.id))
       ]}

    second_response =
      {:last,
       [
         message("7422-5", roster_changed_json(second.id)),
         message("7422-6", roster_changed_json(new_event.id))
       ]}

    test_process = self()
    serve_script(context, [first_response, second_response])
    stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

    start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

    assert_receive {:request, _first_headers}, @network_wait
    assert_receive {:request, second_headers}, @network_wait
    assert {"last-event-id", last_handled_position} in second_headers
    assert_receive {:handled, ^new_event}, @network_wait
    finish(context)
    assert handled_events() == [first, second, third]
  end

  # After rows it skipped for good, the server sends an id with no data.
  test "moves its position on a message with an id and no data, which it hands to no handler",
       context do
    event = roster_changed("0193f1a2-0000-7000-8000-000000000401")
    skipped_up_to = "9"

    first_response =
      {:end, [message("1", roster_changed_json(event.id)), "id: #{skipped_up_to}\n\n"]}

    expect_handled(Bot.DomainEventHandlerMock)

    assert reconnect_position(context, first_response) == skipped_up_to
    assert_received {:handled, Bot.DomainEventHandlerMock, ^event}
  end

  # The server records EventDrafted when an organizer drafts an event.
  # Nothing in Discord reacts to a draft, which only its organizers see,
  # but the bot knows the type: it is handed to the handlers configured,
  # as every known domain event is, and never logged as unknown.
  test "hands an EventDrafted stream message to the handlers as a domain event it knows",
       context do
    envelope_id = "0193f1a2-0000-7000-8000-000000000601"
    position = "7421-12"

    data =
      JSON.encode!(%{
        "type" => "EventDrafted",
        "id" => envelope_id,
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 1,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{
          "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
          "mode" => "fixed_date"
        }
      })

    Bypass.expect_once(
      context.bypass,
      "GET",
      @stream_path,
      serve(["retry: #{@never}\n\n", message(position, data)])
    )

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log(fn ->
        start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, Bot.DomainEventHandlerMock, %Janus.Client.EventDrafted{}},
                       @network_wait
      end)

    refute log =~ "does not know"
  end

  # The server's scheduler records EventTookPlace once a scheduled event's
  # end has passed. Nothing in Discord reacts to it yet, the post keeping
  # its tag and status card, but the bot knows the type: it is handed to
  # the handlers configured, as every known domain event is, and never
  # logged as unknown.
  test "hands an EventTookPlace stream message to the handlers as a domain event it knows",
       context do
    envelope_id = "0193f1a2-0000-7000-8000-000000000602"
    position = "7421-13"

    data =
      JSON.encode!(%{
        "type" => "EventTookPlace",
        "id" => envelope_id,
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 1,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{"event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef"}
      })

    Bypass.expect_once(
      context.bypass,
      "GET",
      @stream_path,
      serve(["retry: #{@never}\n\n", message(position, data)])
    )

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log(fn ->
        start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, Bot.DomainEventHandlerMock, %Janus.Client.EventTookPlace{}},
                       @network_wait
      end)

    refute log =~ "does not know"
  end

  # The server records AttendanceConfirmed when a participant confirms
  # Going, followed by a RosterChanged in the same transaction, which
  # redraws the status card: nothing reacts to AttendanceConfirmed itself,
  # but the bot knows the type: it is handed to the handlers configured,
  # as every known domain event is, and never logged as unknown.
  test "hands an AttendanceConfirmed stream message to the handlers as a domain event it knows",
       context do
    envelope_id = "0193f1a2-0000-7000-8000-000000000603"
    position = "7421-14"

    data =
      JSON.encode!(%{
        "type" => "AttendanceConfirmed",
        "id" => envelope_id,
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 1,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{
          "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
          "person_id" => "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
        }
      })

    Bypass.expect_once(
      context.bypass,
      "GET",
      @stream_path,
      serve(["retry: #{@never}\n\n", message(position, data)])
    )

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log(fn ->
        start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, Bot.DomainEventHandlerMock,
                        %Janus.Client.AttendanceConfirmed{}},
                       @network_wait
      end)

    refute log =~ "does not know"
  end

  # The server records ParticipationDeclined when a Person answers Can't
  # make it, followed by a RosterChanged only when they were on the
  # roster: the bot knows the type, hands it to the handlers configured,
  # as every known domain event is, and never logs it as unknown.
  test "hands a ParticipationDeclined stream message to the handlers as a domain event it knows",
       context do
    envelope_id = "0193f1a2-0000-7000-8000-000000000604"
    position = "7421-15"

    data =
      JSON.encode!(%{
        "type" => "ParticipationDeclined",
        "id" => envelope_id,
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 1,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{
          "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
          "person_id" => "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
        }
      })

    Bypass.expect_once(
      context.bypass,
      "GET",
      @stream_path,
      serve(["retry: #{@never}\n\n", message(position, data)])
    )

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log(fn ->
        start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, Bot.DomainEventHandlerMock,
                        %Janus.Client.ParticipationDeclined{}},
                       @network_wait
      end)

    refute log =~ "does not know"
  end

  # The server records ParticipantWithdrew when a participant on the
  # roster withdraws, followed by a RosterChanged: the bot knows the type,
  # hands it to the handlers configured, as every known domain event is,
  # and never logs it as unknown.
  test "hands a ParticipantWithdrew stream message to the handlers as a domain event it knows",
       context do
    envelope_id = "0193f1a2-0000-7000-8000-000000000605"
    position = "7421-16"

    data =
      JSON.encode!(%{
        "type" => "ParticipantWithdrew",
        "id" => envelope_id,
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 1,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{
          "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
          "person_id" => "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
        }
      })

    Bypass.expect_once(
      context.bypass,
      "GET",
      @stream_path,
      serve(["retry: #{@never}\n\n", message(position, data)])
    )

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log(fn ->
        start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, Bot.DomainEventHandlerMock,
                        %Janus.Client.ParticipantWithdrew{}},
                       @network_wait
      end)

    refute log =~ "does not know"
  end

  # The server archives an event that took place with no expenses: the
  # bot decodes EventArchived and hands it to the handlers configured,
  # never logging it as unknown.
  test "hands an EventArchived stream message to the handlers as a domain event it knows",
       context do
    envelope_id = "0193f1a2-0000-7000-8000-000000000606"
    position = "7421-17"

    data =
      JSON.encode!(%{
        "type" => "EventArchived",
        "id" => envelope_id,
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 4,
        "occurred_at" => "2026-12-01T18:31:00Z",
        "data" => %{"event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef"}
      })

    Bypass.expect_once(
      context.bypass,
      "GET",
      @stream_path,
      serve(["retry: #{@never}\n\n", message(position, data)])
    )

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log(fn ->
        start_stream(context, handlers: [Bot.DomainEventHandlerMock])

        assert_receive {:handled, Bot.DomainEventHandlerMock, %Janus.Client.EventArchived{}},
                       @network_wait
      end)

    refute log =~ "does not know"
  end

  # An organizer set, changed or cleared the place of an event: the bot
  # decodes PlaceSet, its place null once cleared, and hands it to the
  # handlers configured, never logging it as unknown.
  for {label, place} <- [{"a place", "The boathouse, north shore"}, {"a cleared place", nil}] do
    test "hands a PlaceSet stream message with #{label} to the handlers as a domain event it knows",
         context do
      place = unquote(place)
      envelope_id = "0193f1a2-0000-7000-8000-000000000605"
      position = "7421-16"

      data =
        JSON.encode!(%{
          "type" => "PlaceSet",
          "id" => envelope_id,
          "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
          "event_version" => 3,
          "occurred_at" => "2026-12-01T18:30:00Z",
          "data" => %{
            "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
            "person_id" => "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f",
            "place" => place
          }
        })

      Bypass.expect_once(
        context.bypass,
        "GET",
        @stream_path,
        serve(["retry: #{@never}\n\n", message(position, data)])
      )

      expect_handled(Bot.DomainEventHandlerMock)

      log =
        capture_log(fn ->
          start_stream(context, handlers: [Bot.DomainEventHandlerMock])

          assert_receive {:handled, Bot.DomainEventHandlerMock,
                          %Janus.Client.PlaceSet{data: %{place: ^place}}},
                         @network_wait
        end)

      refute log =~ "does not know"
    end
  end

  # The server deploys before the bot, so it can publish a type this bot's
  # client does not know yet.
  # The type here is one the design never names, so no later story brings
  # it into the contract and makes it known.
  test "skips a domain event of a type it does not know and moves its position past it",
       context do
    event_id = "0193f1a2-0000-7000-8000-000000000501"
    position = "7421-11"
    unknown_type = "GuestTeleported"

    data =
      JSON.encode!(%{
        "type" => unknown_type,
        "id" => event_id,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => %{}
      })

    stub_handled()

    log =
      capture_log(fn ->
        assert reconnect_position(context, {:end, [message(position, data)]}) == position
      end)

    refute_received {:handled, _handler, _event}

    assert log =~
             "Skipped the domain event #{event_id} (position #{position}) of type " <>
               "#{unknown_type}, which this bot does not know yet."
  end

  # The server never sends either; a bug or a proxy could, and the stream
  # must not stall on it.
  for {label, data} <- [
        {"is not JSON", "{not json"},
        {"is not a DomainEvent envelope", ~s({"type":"RosterChanged","id":"0193f1a2"})}
      ] do
    test "skips a message whose data #{label} and moves its position past it", context do
      position = "7421-12"
      data = unquote(data)
      stub_handled()

      log =
        capture_log(fn ->
          assert reconnect_position(context, {:end, [message(position, data)]}) == position
        end)

      refute_received {:handled, _handler, _event}

      assert log =~
               "[warning] Skipped the message at position #{position} of the domain event " <>
                 "stream: its data is not a DomainEvent envelope:"
    end
  end

  # The value that did not match can be the whole payload: the warning says
  # where and what was expected, and only the type of what came.
  test "logs where an envelope does not match and the type of what came, not its value",
       context do
    position = "7421-15"
    payload_text = "a payload the log must not hold"

    data =
      JSON.encode!(%{
        "type" => "RosterChanged",
        "id" => "0193f1a2-0000-7000-8000-000000001601",
        "event_id" => "0193f1a2-7b3c-7def-8123-456789abcdef",
        "event_version" => 1,
        "occurred_at" => "2026-12-01T18:30:00Z",
        "data" => payload_text
      })

    expected_reason =
      ~s(its data is not a DomainEvent envelope: invalid_body at ["data"], ) <>
        "expected {Janus.Client.RosterChangedData, :t}, got a binary"

    stub_handled()

    log =
      capture_log(fn ->
        assert reconnect_position(context, {:end, [message(position, data)]}) == position
      end)

    assert log =~ expected_reason
    refute log =~ payload_text
  end

  # The JSON parser's error quotes the bytes it could not read, which are
  # part of the data: the warning says what went wrong and where.
  test "logs where data is not JSON without the bytes it could not read", context do
    position = "7421-16"
    unreadable_bytes = ~S(\uSECR)
    data = ~s({"name":"#{unreadable_bytes}"})

    expected_reason =
      "its data is not a DomainEvent envelope: it is not JSON (unexpected_sequence at byte 9)"

    stub_handled()

    log =
      capture_log(fn ->
        assert reconnect_position(context, {:end, [message(position, data)]}) == position
      end)

    assert log =~ expected_reason
    refute log =~ unreadable_bytes
  end

  test "logs at debug a domain event it skips as already handled, and still moves its position",
       context do
    event = roster_changed("0193f1a2-0000-7000-8000-000000000601")
    replayed_position = "7421-14"

    first_response =
      {:end,
       [
         message("7421-13", roster_changed_json(event.id)),
         message(replayed_position, roster_changed_json(event.id))
       ]}

    expect_handled(Bot.DomainEventHandlerMock)

    log =
      capture_log([level: :debug], fn ->
        assert reconnect_position(context, first_response) == replayed_position
      end)

    assert log =~
             "[debug] Skipped the domain event #{event.id} (position #{replayed_position}), " <>
               "which this bot handled already."
  end

  test "waits the time the server's retry field sets before it reconnects", context do
    server_retry = 10
    first_response = {:end, ["retry: #{server_retry}\n\n"]}
    serve_script(context, [first_response])

    start_stream(context, retry: @never)

    assert_receive {:request, _first_headers}, @network_wait
    assert_receive {:request, _second_headers}, @network_wait
    finish(context)
  end

  # A retry of 0 would make the stream reconnect in a tight loop.
  test "never waits less than the minimum delay before it reconnects", context do
    min_delay = 50
    first_response = {:end, ["retry: 0\n\n"]}
    serve_script(context, [first_response])

    log =
      capture_log(fn ->
        start_stream(context, min_delay: min_delay)
        finish(context)
      end)

    assert List.first(reconnect_delays(log)) == min_delay
  end

  # A retry of 0, doubled, is still 0: the minimum delay is what doubles.
  test "doubles the minimum delay after failed connects when the server's retry is below it",
       context do
    unavailable = {:status, 503}
    min_delay = 10
    max_backoff = 50
    expected_delays = [10, 20, 40, 50]
    serve_script(context, [{:end, ["retry: 0\n\n"]}, unavailable, unavailable, unavailable])

    log =
      capture_log(fn ->
        start_stream(context, min_delay: min_delay, max_backoff: max_backoff)
        finish(context)
      end)

    assert Enum.take(reconnect_delays(log), length(expected_delays)) == expected_delays
  end

  # A retry past what a timer can hold would crash the stream, and a crash
  # replays what it had not saved, at the least.
  test "never waits more than the backoff cap before it reconnects", context do
    max_backoff = 50
    first_response = {:end, ["retry: 99999999999\n\n"]}
    serve_script(context, [first_response])

    log =
      capture_log(fn ->
        start_stream(context, max_backoff: max_backoff)
        finish(context)
      end)

    assert List.first(reconnect_delays(log)) == max_backoff
  end

  # A fixed token must not need a restart: the stream keeps trying.
  test "logs a rejected API token as an error naming SERVER_API_TOKEN, without the token, and retries",
       context do
    unauthorized = 401
    reconnect_delay = 10
    serve_script(context, [{:status, unauthorized}])

    log =
      capture_log(fn ->
        start_stream(context, retry: reconnect_delay)

        assert_receive {:request, _first_headers}, @network_wait
        assert_receive {:request, _second_headers}, @network_wait
        finish(context)
      end)

    assert log =~
             "[error] The server rejected the bot's API token (401) on the domain event " <>
               "stream at http://localhost:#{context.bypass.port}; check SERVER_API_TOKEN."

    refute log =~ @api_token
  end

  for {status, expected_line} <- [
        {406,
         "[error] The server at <base url> answered 406 to the domain event stream: it does not " <>
           "serve text/event-stream there; check that SERVER_BASE_URL is the Janus server."},
        {400,
         "[error] The server at <base url> answered 400 to the domain event stream: it refused " <>
           "the Last-Event-ID the bot sent (none), so the bot reads from the start of the " <>
           "outbox on its next connect."},
        {503,
         "[warning] The domain event stream at <base url> failed: the server answered with " <>
           "status 503."}
      ] do
    test "logs a #{status} answer to the stream request and retries", context do
      reconnect_delay = 10
      base_url = "http://localhost:#{context.bypass.port}"
      expected_line = String.replace(unquote(expected_line), "<base url>", base_url)
      serve_script(context, [{:status, unquote(status)}])

      log =
        capture_log(fn ->
          start_stream(context, retry: reconnect_delay)

          assert_receive {:request, _first_headers}, @network_wait
          assert_receive {:request, _second_headers}, @network_wait
          finish(context)
        end)

      assert log =~ expected_line
    end
  end

  # Sending the refused Last-Event-ID again would be refused again forever;
  # replaying beats losing domain events, and the remembered envelope IDs skip
  # what the bot handled recently.
  test "drops its position after a 400 so the next connect reads from the start", context do
    event_id = "0193f1a2-0000-7000-8000-000000001201"
    refused_position = "5"
    reconnect_delay = 10
    first_response = {:end, [message(refused_position, roster_changed_json(event_id))]}
    serve_script(context, [first_response, {:status, 400}])
    stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> :ok end)

    start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

    assert_receive {:request, _first_headers}, @network_wait
    assert_receive {:request, refused_headers}, @network_wait
    assert {"last-event-id", refused_position} in refused_headers
    assert_receive {:request, third_headers}, @network_wait
    refute List.keymember?(third_headers, "last-event-id", 0)
    finish(context)
  end

  # A SERVER_BASE_URL that points at another service can answer 200 with a
  # page: per the SSE spec that fails the connection.
  test "logs a 200 that is not text/event-stream as an error naming SERVER_BASE_URL and retries",
       context do
    content_type = "text/html; charset=utf-8"
    reconnect_delay = 10
    base_url = "http://localhost:#{context.bypass.port}"

    expected_line =
      "[error] The server at #{base_url} answered the domain event stream with " <>
        "#{content_type}, not text/event-stream; check that SERVER_BASE_URL is the Janus server."

    serve_script(context, [{:content_type, content_type}])

    log =
      capture_log(fn ->
        start_stream(context, retry: reconnect_delay)

        assert_receive {:request, _first_headers}, @network_wait
        assert_receive {:request, _second_headers}, @network_wait
        finish(context)
      end)

    assert log =~ expected_line
  end

  test "backs off from 200s that are not text/event-stream", context do
    not_a_stream = {:content_type, "application/json"}
    reconnect_delay = 10
    max_backoff = 50
    expected_delays = [10, 20, 40]
    serve_script(context, [not_a_stream, not_a_stream, not_a_stream])

    log =
      capture_log(fn ->
        start_stream(context, retry: reconnect_delay, max_backoff: max_backoff)
        finish(context)
      end)

    assert Enum.take(reconnect_delays(log), length(expected_delays)) == expected_delays
  end

  # The media type decides, as the SSE spec has it.
  for content_type <- ["text/event-stream; charset=utf-8", "Text/Event-Stream"] do
    test "reads a stream whose content type is #{content_type}", %{bypass: bypass} = context do
      content_type = unquote(content_type)
      event = roster_changed("0193f1a2-0000-7000-8000-000000001501")

      Bypass.expect_once(
        bypass,
        "GET",
        @stream_path,
        whole(fn conn ->
          conn
          |> Plug.Conn.put_resp_header("content-type", content_type)
          |> Plug.Conn.send_resp(200, message("1", roster_changed_json(event.id)))
        end)
      )

      expect_handled(Bot.DomainEventHandlerMock)

      start_stream(context, handlers: [Bot.DomainEventHandlerMock])

      assert_receive {:handled, Bot.DomainEventHandlerMock, ^event}, @network_wait
    end
  end

  test "doubles the delay after each failed connect in a row, up to the cap", context do
    unavailable = {:status, 503}
    reconnect_delay = 10
    max_backoff = 50
    expected_delays = [10, 20, 40, 50]
    serve_script(context, [unavailable, unavailable, unavailable, unavailable])

    log =
      capture_log(fn ->
        start_stream(context, retry: reconnect_delay, max_backoff: max_backoff)
        finish(context)
      end)

    assert Enum.take(reconnect_delays(log), length(expected_delays)) == expected_delays
  end

  test "starts the delay over once a connect succeeds", context do
    unavailable = {:status, 503}
    keep_alive = {:end, [": keep-alive\n\n"]}
    reconnect_delay = 10
    max_backoff = 50
    expected_delays = [10, 20, 10, 10]
    serve_script(context, [unavailable, unavailable, keep_alive, unavailable])

    log =
      capture_log(fn ->
        start_stream(context, retry: reconnect_delay, max_backoff: max_backoff)
        finish(context)
      end)

    assert Enum.take(reconnect_delays(log), length(expected_delays)) == expected_delays
  end

  # The server answers 200 and sends its retry before it first reads the
  # outbox, and a read that fails for good (a missing table) ends the
  # stream: each such connect is a failure, however it began.
  test "backs off from a stream that ends after only its retry field", context do
    only_retry = {:end, ["retry: 10\n\n"]}
    max_backoff = 50
    expected_delays = [10, 20, 40]
    serve_script(context, [only_retry, only_retry, only_retry])

    log =
      capture_log(fn ->
        start_stream(context, max_backoff: max_backoff)
        finish(context)
      end)

    assert Enum.take(reconnect_delays(log), length(expected_delays)) == expected_delays
  end

  test "logs a server it cannot reach as a warning and retries", context do
    reconnect_delay = 10
    base_url = "http://localhost:#{context.bypass.port}"

    expected_line =
      "The domain event stream at #{base_url} failed before the stream began " <>
        "(connection refused)."

    serve_script(context, [])
    Bypass.down(context.bypass)
    LogForwarder.forward_to_self()

    start_stream(context, retry: reconnect_delay, max_backoff: reconnect_delay)

    assert_receive {:log, :warning, ^expected_line}, @network_wait
    Bypass.up(context.bypass)
    assert_receive {:request, _headers}, @network_wait
    finish(context)
  end

  # Bypass cannot cut a response short, so a bare TCP server answers here:
  # it starts a chunked 200, then closes the connection without the last
  # chunk, as a server that crashes or a network that fails does.
  test "logs a connection that breaks while streaming as a warning and reconnects", context do
    reconnect_delay = 10
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    base_url = "http://localhost:#{port}"

    response_start =
      "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n" <>
        "transfer-encoding: chunked\r\n\r\n6\r\nid: 1\n\r\n"

    LogForwarder.forward_to_self()
    start_stream(context, base_url: base_url, retry: reconnect_delay)

    {:ok, socket} = :gen_tcp.accept(listener, @network_wait)
    {:ok, _request} = :gen_tcp.recv(socket, 0, @network_wait)
    :ok = :gen_tcp.send(socket, response_start)
    :ok = :gen_tcp.close(socket)

    assert_receive {:log, :warning, "The domain event stream at " <> _rest = line}, @network_wait
    assert line =~ "#{base_url} broke while streaming:"
    assert {:ok, _reconnect} = :gen_tcp.accept(listener, @network_wait)
  end

  # The server answered, so it is reachable, but no byte of the stream came
  # before the connection closed.
  test "logs a 200 that closes before its first byte of stream as failed before it began",
       context do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    base_url = "http://localhost:#{port}"
    expected_start = "The domain event stream at #{base_url} failed before the stream began ("

    response_head =
      "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n" <>
        "transfer-encoding: chunked\r\n\r\n"

    LogForwarder.forward_to_self()
    start_stream(context, base_url: base_url)

    {:ok, socket} = :gen_tcp.accept(listener, @network_wait)
    {:ok, _request} = :gen_tcp.recv(socket, 0, @network_wait)
    :ok = :gen_tcp.send(socket, response_head)
    :ok = :gen_tcp.close(socket)

    assert_receive {:log, :warning, ^expected_start <> _cause}, @network_wait
  end

  # A stream that never ends its line or message would grow the parser without
  # bound, and cutting it short would hand on a truncated stream message.
  test "drops a connection that sends more than it may hold without ending a message",
       context do
    max_pending_bytes = 16
    endless_line = "data: " <> String.duplicate("x", 32)
    base_url = "http://localhost:#{context.bypass.port}"

    expected_line =
      "The domain event stream at #{base_url} sent more than #{max_pending_bytes} bytes " <>
        "without ending a message, so the bot dropped the connection."

    serve_script(context, [{:end, [endless_line]}])
    LogForwarder.forward_to_self()

    start_stream(context, retry: 10, max_pending_bytes: max_pending_bytes)

    assert_receive {:log, :warning, ^expected_line}, @network_wait
    assert_receive {:request, _first_headers}, @network_wait
    assert_receive {:request, _second_headers}, @network_wait
    finish(context)
  end

  # The connection proved healthy with a keep-alive, but what it sent next
  # could not be read: the drop still counts as a failed connect.
  test "backs off from a connection it dropped for sending more than it may hold", context do
    max_pending_bytes = 16
    reconnect_delay = 10
    endless_line = "data: " <> String.duplicate("x", 32)
    expected_delays = [10, 20]
    connected = "Connected to the domain event stream at http://localhost:#{context.bypass.port}"

    serve_script(context, [{:status, 503}, {:gated, ": keep-alive\n\n", endless_line}])
    LogForwarder.forward_to_self()

    start_stream(context, retry: reconnect_delay, max_pending_bytes: max_pending_bytes)

    assert_receive {:gated, server}, @network_wait
    assert_receive {:log, :info, ^connected <> _resume_point}, @network_wait
    send(server, :write_the_rest)
    finish(context)

    assert Enum.take(logged_reconnect_delays(), length(expected_delays)) == expected_delays
  end

  # A connection can die without either side closing it (a vanished peer, a
  # proxy that drops it), and a request can hang before any answer. The
  # server writes at least a keep-alive comment every 15 seconds, so
  # silence past the stall timeout means the connection is gone. The stall
  # timeout counts from the connect, so while streaming it outlasts the
  # accept, read and write of a loaded machine, or the watchdog could fire
  # before the id arrives.
  for {label, sent_before_silence, stall_timeout, expected_position} <- [
        {"before the server answers", "", 100, nil},
        {"while streaming",
         "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n" <>
           "transfer-encoding: chunked\r\n\r\n7\r\nid: 7\n\n\r\n", 1_000, "7"}
      ] do
    test "drops a connection that sends nothing for the stall timeout #{label} and reconnects",
         context do
      stall_timeout = unquote(stall_timeout)
      reconnect_delay = 10
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
      {:ok, port} = :inet.port(listener)
      base_url = "http://localhost:#{port}"

      expected_line =
        "The domain event stream at #{base_url} sent nothing for #{stall_timeout} ms, " <>
          "so the bot dropped the connection."

      LogForwarder.forward_to_self()

      start_stream(context,
        base_url: base_url,
        retry: reconnect_delay,
        stall_timeout: stall_timeout
      )

      {:ok, socket} = :gen_tcp.accept(listener, @network_wait)
      {:ok, _request} = :gen_tcp.recv(socket, 0, @network_wait)
      :ok = :gen_tcp.send(socket, unquote(sent_before_silence))

      assert_receive {:log, :warning, ^expected_line}, stall_timeout + @network_wait
      {:ok, reconnect} = :gen_tcp.accept(listener, @network_wait)
      {:ok, request} = :gen_tcp.recv(reconnect, 0, @network_wait)
      assert last_event_id(request) == unquote(expected_position)
    end
  end

  defp last_event_id(raw_request) do
    case Regex.run(~r/^last-event-id: (.*)\r$/mi, raw_request) do
      [_line, value] -> value
      nil -> nil
    end
  end

  # The delays the stream logged it would wait before each reconnect. The
  # one after the script's last response may or may not be logged yet.
  defp reconnect_delays(log) do
    ~r/Reconnecting to the domain event stream at \S+ in (\d+) ms/
    |> Regex.scan(log, capture: :all_but_first)
    |> Enum.map(fn [delay] -> String.to_integer(delay) end)
  end

  test "goes on with the next stream message after a handler fails", context do
    first = roster_changed("0193f1a2-0000-7000-8000-000000000701")
    second = roster_changed("0193f1a2-0000-7000-8000-000000000702")
    test_process = self()

    last_response =
      {:last,
       [message("1", roster_changed_json(first.id)), message("2", roster_changed_json(second.id))]}

    serve_script(context, [last_response])
    stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> raise "the handler broke" end)
    stub(Bot.OtherDomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

    log =
      capture_log(fn ->
        stream =
          start_stream(context,
            handlers: [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]
          )

        assert_receive {:handled, ^second}, @network_wait
        finish(context)
        # Returns once the stream finished the dispatch it is in, logging
        # included.
        _state = :sys.get_state(stream)
      end)

    assert_received {:handled, ^first}

    assert log =~
             "The domain event handler Bot.DomainEventHandlerMock failed on RosterChanged " <>
               "#{first.id} (position 1)"

    assert log =~
             "The domain event handler Bot.DomainEventHandlerMock failed on RosterChanged " <>
               "#{second.id} (position 2)"
  end

  test "logs where it resumes each time it connects", context do
    event_id = "0193f1a2-0000-7000-8000-000000000801"
    reconnect_delay = 10
    base_url = "http://localhost:#{context.bypass.port}"
    position = "7421-5"
    first_response = {:end, [message(position, roster_changed_json(event_id))]}

    first_line =
      "Connected to the domain event stream at #{base_url}, reading from the start of the outbox."

    second_line =
      "Connected to the domain event stream at #{base_url}, resuming after position #{position}."

    serve_script(context, [first_response])
    stub(Bot.DomainEventHandlerMock, :handle_event, fn _event -> :ok end)
    LogForwarder.forward_to_self()

    start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

    assert_receive {:log, :info, ^first_line}, @network_wait
    assert_receive {:log, :info, ^second_line}, @network_wait
    finish(context)
  end

  # The server ends every stream when it shuts down, on each deploy.
  test "logs at info that the server ended the stream", context do
    reconnect_delay = 10
    base_url = "http://localhost:#{context.bypass.port}"
    expected_line = "The server ended the domain event stream at #{base_url}."
    serve_script(context, [{:end, []}])
    LogForwarder.forward_to_self()

    start_stream(context, retry: reconnect_delay)

    assert_receive {:log, :info, ^expected_line}, @network_wait
    finish(context)
  end

  # A port out of range makes the HTTP client's connection pool exit with
  # the error and its stack, rather than return an error. The stream logs
  # it once, naming the error, without the arguments of the stack frames,
  # and keeps trying; the connection process writes no crash report.
  test "logs a stream request that exits with an error by its exception and retries", context do
    reconnect_delay = 10
    base_url = "http://localhost:99999"

    expected_start =
      "The domain event stream request to #{base_url} crashed: ** (FunctionClauseError)"

    # The top frame's arguments start with the address it connects to.
    frame_arguments = "{127, 0, 0, 1}"
    LogForwarder.forward_to_self()

    start_stream(context,
      base_url: base_url,
      retry: reconnect_delay,
      max_backoff: reconnect_delay
    )

    assert_receive {:log, :error, ^expected_start <> first_crash}, @network_wait
    assert_receive {:log, :error, ^expected_start <> _second_crash}, @network_wait
    refute first_crash =~ frame_arguments
    _proxy_state = :sys.get_state(:logger_proxy)
    refute_received {:log, _level, "Process " <> _crash_report}
  end

  # A SERVER_BASE_URL without http:// or https:// makes the HTTP client
  # raise in the connection process. The stream logs it once: the runtime's
  # own report of a crashed process would print the stack frames with their
  # arguments, which can hold the request's headers.
  test "logs a stream request that raises once, with no crash report of its own", context do
    base_url = "ftp://localhost:#{context.bypass.port}"
    expected_start = "The domain event stream request to #{base_url} crashed: "
    LogForwarder.forward_to_self()

    start_stream(context, base_url: base_url, retry: 10, max_backoff: 10)

    assert_receive {:log, :error, ^expected_start <> first_crash}, @network_wait
    assert_receive {:log, :error, ^expected_start <> _second_crash}, @network_wait
    refute first_crash =~ @api_token
    # The runtime hands its report of a crashed process to the logger
    # proxy, which logs it in its own time.
    _proxy_state = :sys.get_state(:logger_proxy)
    refute_received {:log, _level, "Process " <> _crash_report}
  end

  # The HTTP client's message names the scheme it refused and the URL, which
  # every line of the stream names already: it holds no secret, and tells
  # the Janus admin what to fix.
  test "names the invalid scheme of a SERVER_BASE_URL it cannot request", context do
    base_url = "ftp://localhost:#{context.bypass.port}"
    expected_start = "The domain event stream request to #{base_url} crashed: "
    refused_scheme = ~s(invalid scheme "ftp")
    expected_hint = "check that SERVER_BASE_URL starts with http:// or https://."
    LogForwarder.forward_to_self()

    start_stream(context, base_url: base_url)

    assert_receive {:log, :error, ^expected_start <> crash}, @network_wait
    assert crash =~ refused_scheme
    assert crash =~ expected_hint
  end

  # The connection process catches what its request raises, so only an exit
  # signal from another process, such as one a Janus admin sends from a
  # remote console, ends it with any other reason. That reason can hold
  # anything: the stream logs only its shape.
  test "logs only the shape of an exit signal that ends the connection", context do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    base_url = "http://localhost:#{port}"
    exit_reason = {:stopped_by, @api_token}

    expected_line =
      "The domain event stream request to #{base_url} crashed: ** (exit) a tuple of 2 elements"

    LogForwarder.forward_to_self()
    stream = start_stream(context, base_url: base_url)
    {:ok, _socket} = :gen_tcp.accept(listener, @network_wait)

    Process.exit(:sys.get_state(stream).connection, exit_reason)

    assert_receive {:log, :error, ^expected_line}, @network_wait
  end

  # No process sends the stream anything else today, but a crash would cost
  # a restart and a replay of what it had not saved, so a stray message
  # must not cause one.
  # The server here takes the request and never answers, so the stream's
  # state holds still while the test compares it.
  test "logs at debug a message it does not expect and keeps going", context do
    unexpected = {:unexpected, make_ref()}
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    stream = start_stream(context, base_url: "http://localhost:#{port}")
    {:ok, _socket} = :gen_tcp.accept(listener, @network_wait)
    state_before = :sys.get_state(stream)

    log =
      capture_log([level: :debug], fn ->
        send(stream, unexpected)
        assert :sys.get_state(stream) == state_before
      end)

    assert log =~ "[debug] The domain event stream ignored an unexpected message:"
  end

  # When the bot reads from the start (no checkpoint, or after a 400), the
  # server replays the whole outbox at network speed,
  # while handlers paced by Discord's rate limits take their time: the
  # socket is read only as fast as the stream handles what it read, so the
  # rest waits in the server, not in the stream's memory.
  test "reads no more of the stream while a handler is still at work",
       %{bypass: bypass} = context do
    first = roster_changed("0193f1a2-0000-7000-8000-000000001301")
    second = roster_changed("0193f1a2-0000-7000-8000-000000001302")
    third = roster_changed("0193f1a2-0000-7000-8000-000000001303")
    quiet_time = 500
    test_process = self()

    Bypass.expect_once(
      bypass,
      "GET",
      @stream_path,
      whole(fn conn ->
        conn = conn |> as_event_stream() |> Plug.Conn.send_chunked(200)
        {:ok, conn} = Plug.Conn.chunk(conn, message("1", roster_changed_json(first.id)))
        send(test_process, {:serving, self()})
        receive do: (:write_the_rest -> :ok)
        {:ok, conn} = Plug.Conn.chunk(conn, message("2", roster_changed_json(second.id)))
        {:ok, conn} = Plug.Conn.chunk(conn, message("3", roster_changed_json(third.id)))
        send(test_process, :served)
        conn
      end)
    )

    stub(Bot.DomainEventHandlerMock, :handle_event, fn
      ^first ->
        send(test_process, {:working, self()})
        receive do: (:done -> :ok)

      event ->
        report_handled(event, test_process)
    end)

    stream =
      start_stream(context, handlers: [Bot.DomainEventHandlerMock], handler_timeout: @never)

    assert_receive {:working, handler}, @network_wait
    assert_receive {:serving, server}, @network_wait
    1 = :erlang.trace(stream, true, [:receive])
    send(server, :write_the_rest)
    assert_receive :served, @network_wait

    # The stream waits on its handler and nothing else is due: the only
    # message that could reach it is more of the stream.
    refute_receive {:trace, ^stream, :receive, _message}, quiet_time

    send(handler, :done)
    assert_receive {:handled, ^second}, @network_wait
    assert_receive {:handled, ^third}, @network_wait
  end

  # While the stream handles a chunk it reads nothing more, so that time is
  # no silence from the server. The stall timeout outlasts a connect on a
  # loaded machine, and the handler outlasts the stall timeout.
  test "does not count the time its handlers take as silence from the server", context do
    event = roster_changed("0193f1a2-0000-7000-8000-000000001401")
    stall_timeout = 1_000
    handler_time = 1_500
    base_url = "http://localhost:#{context.bypass.port}"

    stall_line =
      "The domain event stream at #{base_url} sent nothing for #{stall_timeout} ms, " <>
        "so the bot dropped the connection."

    ended_line = "The server ended the domain event stream at #{base_url}."
    test_process = self()
    serve_script(context, [{:last, [message("1", roster_changed_json(event.id))]}])

    stub(Bot.DomainEventHandlerMock, :handle_event, fn ^event ->
      send(test_process, {:working, self()})
      receive do: (:done -> :ok)
    end)

    LogForwarder.forward_to_self()

    start_stream(context,
      handlers: [Bot.DomainEventHandlerMock],
      handler_timeout: @never,
      stall_timeout: stall_timeout
    )

    assert_receive {:working, handler}, @network_wait
    refute_receive {:log, :warning, ^stall_line}, handler_time
    send(handler, :done)
    assert_receive {:log, :info, ^ended_line}, @network_wait
    refute_received {:log, :warning, ^stall_line}
  end

  # A crash report of the stream process prints its state.
  test "keeps the API token out of its inspected state", context do
    serve_script(context, [])

    stream = start_stream(context, [])
    finish(context)

    refute inspect(:sys.get_state(stream)) =~ @api_token
  end

  # The server sends an id with every stream message. A message without one, as
  # a proxy or a later server could send, carries no position (SSE keeps the
  # last ID) and must not send the bot back to the start of the outbox.
  test "keeps its position on a stream message that comes without an id", context do
    first = roster_changed("0193f1a2-0000-7000-8000-000000000901")
    second = roster_changed("0193f1a2-0000-7000-8000-000000000902")
    last_id = "4"

    first_response =
      {:end,
       [
         message(last_id, roster_changed_json(first.id)),
         "data: #{roster_changed_json(second.id)}\n\n"
       ]}

    expect_handled(Bot.DomainEventHandlerMock, 2)

    assert reconnect_position(context, first_response) == last_id
    assert_received {:handled, Bot.DomainEventHandlerMock, ^second}
  end

  # The envelope ID decides, never the position: the position is an opaque
  # token the bot never compares, so it keeps no filter of its own on it,
  # whatever the token looks like.
  test "hands on a new domain event whatever its position looks like", context do
    first = roster_changed("0193f1a2-0000-7000-8000-000000001001")
    second = roster_changed("0193f1a2-0000-7000-8000-000000001002")
    second_position = "7420-3"

    first_response =
      {:end,
       [
         message("7421-9", roster_changed_json(first.id)),
         message(second_position, roster_changed_json(second.id))
       ]}

    expect_handled(Bot.DomainEventHandlerMock, 2)

    assert reconnect_position(context, first_response) == second_position
    assert_received {:handled, Bot.DomainEventHandlerMock, ^first}
    assert_received {:handled, Bot.DomainEventHandlerMock, ^second}
  end

  test "hands on again a domain event whose ID it forgot past its capacity", context do
    capacity = 1
    first = roster_changed("0193f1a2-0000-7000-8000-000000001101")
    second = roster_changed("0193f1a2-0000-7000-8000-000000001102")
    test_process = self()

    last_response =
      {:last,
       [
         message("1", roster_changed_json(first.id)),
         message("2", roster_changed_json(second.id)),
         message("3", roster_changed_json(first.id))
       ]}

    serve_script(context, [last_response])
    stub(Bot.DomainEventHandlerMock, :handle_event, &report_handled(&1, test_process))

    start_stream(context, handlers: [Bot.DomainEventHandlerMock], recent_event_ids: capacity)

    assert_receive {:handled, ^first}, @network_wait
    assert_receive {:handled, ^second}, @network_wait
    assert_receive {:handled, ^first}, @network_wait
    finish(context)
  end

  # A server as the bot sees it: it keeps the stream's checkpoint, and streams
  # the stream messages past the Last-Event-ID it gets, in order, each with its
  # position, then a retry field that keeps the stream from reconnecting during
  # the test. It tells the test process of every stream request, with its
  # Last-Event-ID, of every checkpoint saved, and once it wrote a stream
  # response whole: a test waits for that before it stops the stream, so that
  # stopping it does not cut a response Bypass still serves.
  defp start_fake_server(context, events) do
    test_process = self()
    server = start_supervised!({Agent, fn -> %{checkpoint: nil, events: events} end})

    Bypass.stub(
      context.bypass,
      "GET",
      "/api/domain-events/consumers/bot/position",
      whole(fn conn ->
        body = checkpoint_body(Agent.get(server, & &1.checkpoint))

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, JSON.encode!(body))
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
        send(test_process, {:checkpoint_saved, position})

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, JSON.encode!(%{"consumer" => "bot", "position" => position}))
      end)
    )

    Bypass.stub(
      context.bypass,
      "GET",
      @stream_path,
      whole(fn conn ->
        last_event_id = List.first(Plug.Conn.get_req_header(conn, "last-event-id"))
        send(test_process, {:stream_requested, last_event_id})
        past = events_past(Agent.get(server, & &1.events), last_event_id)

        chunks =
          for {position, event} <- past, do: message(position, roster_changed_json(event.id))

        conn = write_chunks(conn, chunks ++ ["retry: #{@never}\n\n"])
        send(test_process, {:stream_served, last_event_id})
        conn
      end)
    )

    server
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

  # Serves `first_response`, then returns the Last-Event-ID the stream sends
  # when it reconnects.
  defp reconnect_position(context, first_response) do
    reconnect_delay = 10
    serve_script(context, [first_response])
    start_stream(context, handlers: [Bot.DomainEventHandlerMock], retry: reconnect_delay)

    assert_receive {:request, _first_headers}, @network_wait
    assert_receive {:request, second_headers}, @network_wait
    finish(context)
    second_headers |> List.keyfind("last-event-id", 0) |> elem(1)
  end

  defp report_handled(event, test_process) do
    send(test_process, {:handled, event})
    :ok
  end

  # The next `count` domain events handled and positions saved, in the order
  # they came.
  defp checkpoint_order(0), do: []

  defp checkpoint_order(count) do
    receive do
      {:handled, _event} = handled -> [handled | checkpoint_order(count - 1)]
      {:saved, _position} = saved -> [saved | checkpoint_order(count - 1)]
    after
      @network_wait -> []
    end
  end

  # The domain events handled so far, in the order they were handled.
  defp handled_events do
    receive do
      {:handled, event} -> [event | handled_events()]
    after
      0 -> []
    end
  end

  defp message(id, data), do: "id: #{id}\ndata: #{data}\n\n"

  # A replay of the parked stream message at `position`, as the server sends
  # it: event: replay, no id, its position, replay number (the first) and
  # envelope in the data.
  defp replay(position, envelope_json) do
    "event: replay\ndata: " <>
      ~s({"position":"#{position}","replay":1,"domain_event":#{envelope_json}}) <> "\n\n"
  end

  # Answers the requests in turn with the responses in `responses`, then
  # the next one with `{:last, []}`:
  #
  # - `{:end, chunks}`: a 200 that writes the chunks, then ends, as the
  #   server's stream does when it shuts down.
  # - `{:status, status}`: a response with that status and an error body.
  # - `{:content_type, content_type}`: a 200 with that content type and a
  #   page as its body.
  # - `{:gated, first_chunk, rest_chunk}`: a 200 that writes the first
  #   chunk, tells the test process `{:gated, server}`, waits for
  #   `:write_the_rest`, then writes the rest and ends.
  # - `{:last, chunks}`: the script's last response, a 200 that writes the
  #   chunks, then a retry field that keeps the stream from reconnecting
  #   during the test, then ends. `finish/1` waits for it.
  #
  # Each request is reported to the test process as `{:request, headers}`.
  defp serve_script(context, responses) do
    test_process = self()
    script = start_supervised!({Agent, fn -> responses end})

    Bypass.expect(
      context.bypass,
      "GET",
      @stream_path,
      whole(fn conn ->
        send(test_process, {:request, conn.req_headers})
        response = Agent.get_and_update(script, &next_response/1)
        respond(conn, response, test_process)
      end)
    )
  end

  defp next_response([response | rest]), do: {response, rest}
  defp next_response([]), do: {{:last, []}, []}

  defp respond(conn, {:end, chunks}, _test_process), do: write_chunks(conn, chunks)

  defp respond(conn, {:status, status}, _test_process),
    do: Plug.Conn.send_resp(conn, status, ~s({"errors":{"detail":"refused"}}))

  defp respond(conn, {:content_type, content_type}, _test_process) do
    conn
    |> Plug.Conn.put_resp_header("content-type", content_type)
    |> Plug.Conn.send_resp(200, "<html><body>Not the Janus server</body></html>")
  end

  defp respond(conn, {:gated, first_chunk, rest_chunk}, test_process) do
    conn = write_chunks(conn, [first_chunk])
    send(test_process, {:gated, self()})
    receive do: (:write_the_rest -> :ok)
    {:ok, conn} = Plug.Conn.chunk(conn, rest_chunk)
    conn
  end

  defp respond(conn, {:last, chunks}, test_process) do
    conn = write_chunks(conn, chunks ++ ["retry: #{@never}\n\n"])
    send(test_process, :last_served)
    conn
  end

  # Writes the chunks in one write: the stream may drop the connection, or
  # crash, on what one of them holds, and a write after that would wait
  # for Cowboy forever (see Bot.Test.WholeResponse).
  defp write_chunks(conn, chunks) do
    conn = conn |> as_event_stream() |> Plug.Conn.send_chunked(200)
    {:ok, conn} = Plug.Conn.chunk(conn, chunks)
    conn
  end

  # The content type the server's stream answers with.
  defp as_event_stream(conn), do: Plug.Conn.put_resp_content_type(conn, "text/event-stream", nil)

  # The reconnect delays logged so far, from the lines forwarded to the
  # test process.
  defp logged_reconnect_delays do
    receive do
      {:log, :info, "Reconnecting to the domain event stream at " <> _rest = line} ->
        reconnect_delays(line) ++ logged_reconnect_delays()
    after
      0 -> []
    end
  end

  # Waits until the script's last response was written: the stream then
  # sends no request for the rest of the test, so the test ends with no
  # response Bypass still serves. It waits one round trip at a time, each
  # request of the script starting the wait over, so that a script of
  # several responses and reconnect delays does not share one wait on a
  # loaded machine.
  defp finish(context) do
    receive do
      :last_served -> :ok
      {:request, _headers} -> finish(context)
    after
      @network_wait ->
        flunk("The script's next request or last response took over #{@network_wait} ms.")
    end
  end

  # Answers like the server: a chunked 200 that writes the chunks, then
  # ends, as the server's stream does when it shuts down. It tells the test
  # process once it wrote them all: a test waits for it before it ends, so
  # that stopping the stream does not cut a response Bypass still serves.
  defp serve(chunks) do
    test_process = self()

    whole(fn conn ->
      conn = write_chunks(conn, chunks)
      send(test_process, :served)
      conn
    end)
  end

  # The handler tells the test process about every domain event it gets, without
  # expecting any.
  defp stub_handled do
    test_process = self()

    stub(Bot.DomainEventHandlerMock, :handle_event, fn event ->
      send(test_process, {:handled, Bot.DomainEventHandlerMock, event})
      :ok
    end)
  end

  # The handler tells the test process about every domain event it gets.
  defp expect_handled(handler, times \\ 1) do
    test_process = self()

    expect(handler, :handle_event, times, fn event ->
      send(test_process, {:handled, handler, event})
      :ok
    end)
  end

  # A stream its supervisor does not restart, for the tests where it
  # crashes.
  defp start_temporary_stream(context, options) do
    child_spec =
      Supervisor.child_spec({DomainEventStream, stream_options(context, options)},
        restart: :temporary
      )

    start_supervised!(child_spec)
  end

  defp start_stream(context, options),
    do: start_supervised!({DomainEventStream, stream_options(context, options)})

  defp stream_options(context, options) do
    defaults = [
      base_url: "http://localhost:#{context.bypass.port}",
      api_token: @api_token,
      handlers: [],
      task_supervisor: context.task_supervisor,
      handler_timeout: 1_000,
      retry: @never,
      min_delay: 1,
      max_backoff: @never,
      stall_timeout: @never,
      recent_event_ids: 100,
      recent_event_versions: 100,
      max_pending_bytes: 1_048_576,
      consumer: "bot",
      checkpoints: Bot.StreamCheckpointsMock,
      checkpoint_retry: @never,
      parked_stream_messages: Bot.ParkedStreamMessagesMock,
      frozen_events: Bot.FrozenEventsMock,
      # The test process gets the status card edits' marks, as casts.
      status_card_edits: self(),
      crash_restart_delay: 0
    ]

    Keyword.merge(defaults, options)
  end
end
