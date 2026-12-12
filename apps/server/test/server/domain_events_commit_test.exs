defmodule Server.DomainEventsCommitTest do
  # These tests commit for real, outside the SQL sandbox, because what they
  # show depends on a real commit. Each one drops its notebook and deletes its
  # outbox rows afterwards. Not async: ExUnit runs these after the async
  # tests, so no other test's open transaction holds back the visibility
  # horizon the readers here wait on.
  use Server.DataCase, async: false

  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEvents
  alias Server.DomainEvents.{Bus, Feed, Outbox, Position, Published}
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.{NoteWritten, WireEvent}
  alias ServerWeb.{ChunkSpy, DomainEventStream, Sse, StreamPosition}

  @read_limit 100
  # A ceiling, not a delay: with nothing else holding the horizon these
  # tests pass in milliseconds. It is long because a transaction another
  # checkout's test run holds open on the shared Postgres cluster holds
  # the horizon too, and must not fail a run for nothing.
  @horizon_wait 30_000
  @horizon_poll 20

  setup do
    tasks = start_supervised!(Task.Supervisor)
    notebook = Fixture.outside_sandbox(tasks, &Fixture.create_notebook!/0)

    # on_exit runs in a process of its own, after the test's supervised
    # processes have stopped; it holds no sandbox connection to keep apart.
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> Fixture.drop_notebook!(notebook) end) end)
    %{notebook: notebook, tasks: tasks}
  end

  test "dispatches each domain event to its handlers once the command has committed", %{
    notebook: notebook,
    tasks: tasks
  } do
    body = "Bring the tent"
    expected_type = "NoteWritten"
    test_pid = self()

    # Reads from another connection, which only sees committed rows.
    spy = fn published ->
      committed =
        Fixture.outside_sandbox(tasks, fn ->
          {Fixture.notes(notebook), Fixture.outbox(notebook)}
        end)

      send(test_pid, {:handled, published, committed})
      :ok
    end

    bus = Bus.on(Bus.new(tasks), NoteWritten, :spy, spy)

    work = fn ->
      note_id = Fixture.write_note(notebook, body)
      {:ok, note_id, [NoteWritten.new(notebook, note_id, body)]}
    end

    {:ok, _note_id, _published} =
      Sandbox.unboxed_run(Repo, fn -> DomainEvents.transact(work, bus: bus) end)

    assert_receive {:handled, published, committed}

    assert %{
             __struct__: Published,
             type: ^expected_type,
             event: %NoteWritten{body: ^body},
             sequence: sequence,
             event_id: event_id,
             occurred_at: %DateTime{}
           } = published

    assert is_integer(sequence)
    assert is_binary(event_id)
    assert {[^body], [%{type: ^expected_type}]} = committed
  end

  test "another connection sees a command's state change and outbox row only once it commits",
       %{notebook: notebook, tasks: tasks} do
    body = "Bring the tent"
    expected_type = "NoteWritten"
    handler_id = {__MODULE__, notebook}

    :ok =
      :telemetry.attach(
        handler_id,
        [:server, :repo, :query],
        &__MODULE__.read_committed_at_outbox_insert/4,
        %{test_pid: self(), notebook: notebook, tasks: tasks}
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    {:ok, _note_ids, _published} =
      Sandbox.unboxed_run(Repo, fn ->
        DomainEvents.transact(Fixture.write_notes(notebook, [body]))
      end)

    assert_received {:committed_at_outbox_insert, {[], []}}

    assert {[^body], [%{type: ^expected_type, payload: %{"body" => ^body}}]} =
             Fixture.outside_sandbox(tasks, fn ->
               {Fixture.notes(notebook), Fixture.outbox(notebook)}
             end)
  end

  # Runs in the transacting process right after the outbox insert, before the
  # commit, and reports what another connection sees at that point.
  def read_committed_at_outbox_insert(_event, _measurements, metadata, config) do
    if self() == config.test_pid and metadata.source == "outbox" do
      committed =
        Fixture.outside_sandbox(config.tasks, fn ->
          {Fixture.notes(config.notebook), Fixture.outbox(config.notebook)}
        end)

      send(config.test_pid, {:committed_at_outbox_insert, committed})
    end
  end

  # Two commands that record domain events must not take turns: a transaction
  # that has appended and is still open must not hold up another one's append or
  # commit.
  test "an append commits while another appending transaction is still open",
       %{notebook: notebook, tasks: tasks} do
    first_event = NoteWritten.new(notebook, 1, "Bring the tent")
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    # Far longer than an insert and a commit take, far shorter than the
    # wait of an append that queues behind the open transaction.
    commit_limit = 2_000

    first =
      hold_open_after(tasks, fn ->
        Outbox.append(Server.DomainEventsFixture.versioned([first_event]))
      end)

    assert_receive {:held_open, first_pid, _first_published}

    second =
      Task.Supervisor.async(tasks, fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.transact(fn ->
            {:ok, Outbox.append(Server.DomainEventsFixture.versioned([second_event]))}
          end)
        end)
      end)

    second_result = Task.yield(second, commit_limit)

    send(first_pid, :commit)
    {:ok, _first_published} = Task.await(first)
    _second_result = second_result || Task.await(second)

    assert {:ok, {:ok, [%Published{}]}} = second_result
  end

  # With a plain sequence, a transaction that took the lower number but
  # commits later becomes visible after a reader has already moved past the
  # higher one, and that reader skips it for good.
  test "a reader that resumes from its position gets a domain event whose transaction commits after a later one",
       %{notebook: notebook, tasks: tasks} do
    first_event = NoteWritten.new(notebook, 1, "Bring the tent")
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    start = Position.start()

    first =
      hold_open_after(tasks, fn ->
        Outbox.append(Server.DomainEventsFixture.versioned([first_event]))
      end)

    assert_receive {:held_open, first_pid, [first_published]}

    {:ok, [second_published]} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([second_event]))}
        end)
      end)

    read_while_first_open = read_notebook(tasks, notebook, start)

    send(first_pid, :commit)
    {:ok, _first_published} = Task.await(first)
    read_after_commit = await_notebook_events(tasks, notebook, start, 2)

    assert read_while_first_open == []

    assert Enum.map(read_after_commit, & &1.event_id) == [
             first_published.event_id,
             second_published.event_id
           ]
  end

  # The first transaction holds the lower transaction ID, since it wrote
  # first, but appends after the second one, so its row has the higher
  # sequence. The stream order is the transaction ID first: ordering by
  # sequence would serve the second transaction's domain event first.
  test "a reader gets the domain events of the older transaction first, even when its row has the higher sequence",
       %{notebook: notebook, tasks: tasks} do
    first_body = "Bring the tent"
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    start = Position.start()
    test_pid = self()

    first =
      hold_open_after(tasks, fn ->
        note_id = Fixture.write_note(notebook, first_body)
        send(test_pid, :first_wrote)

        receive do
          :append ->
            Outbox.append(
              Server.DomainEventsFixture.versioned([
                NoteWritten.new(notebook, note_id, first_body)
              ])
            )
        end
      end)

    assert_receive :first_wrote

    {:ok, [second_published]} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([second_event]))}
        end)
      end)

    send(first.pid, :append)
    assert_receive {:held_open, first_pid, [first_published]}
    read_while_first_open = read_notebook(tasks, notebook, start)

    send(first_pid, :commit)
    {:ok, _first_published} = Task.await(first)
    read_after_commit = await_notebook_events(tasks, notebook, start, 2)

    assert first_published.sequence > second_published.sequence
    assert read_while_first_open == []

    assert Enum.map(read_after_commit, & &1.event_id) == [
             first_published.event_id,
             second_published.event_id
           ]
  end

  # The skip itself: the older transaction (lower transaction ID) appends
  # last, so with the higher sequence, and commits first, and a reader
  # serves its domain event. The younger one, whose row has the lower sequence,
  # commits after that. A reader resuming after a sequence would skip it
  # for good; the younger transaction's ID is above the reader's position.
  test "a reader that resumes after an older transaction's domain event gets a younger one's domain event with a lower sequence",
       %{notebook: notebook, tasks: tasks} do
    first_body = "Bring the tent"
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    start = Position.start()
    test_pid = self()

    first =
      hold_open_after(tasks, fn ->
        note_id = Fixture.write_note(notebook, first_body)
        send(test_pid, :first_wrote)

        receive do
          :append ->
            Outbox.append(
              Server.DomainEventsFixture.versioned([
                NoteWritten.new(notebook, note_id, first_body)
              ])
            )
        end
      end)

    assert_receive :first_wrote

    second =
      hold_open_after(tasks, fn ->
        Outbox.append(Server.DomainEventsFixture.versioned([second_event]))
      end)

    assert_receive {:held_open, second_pid, [second_published]}

    send(first.pid, :append)
    assert_receive {:held_open, first_pid, [first_published]}
    send(first_pid, :commit)
    {:ok, _first_published} = Task.await(first)
    [first_read] = await_notebook_events(tasks, notebook, start, 1)

    send(second_pid, :commit)
    {:ok, _second_published} = Task.await(second)
    resumed = await_notebook_events(tasks, notebook, Position.of(first_read), 1)

    assert second_published.sequence < first_published.sequence
    assert first_read.event_id == first_published.event_id
    assert Enum.map(resumed, & &1.event_id) == [second_published.event_id]
  end

  # A transaction left open anywhere on the cluster holds every reader
  # back, silently: the read says so, with the horizon it read behind, so
  # the stream can tell a quiet outbox from a stalled one.
  test "a read held back by an older open transaction says so, with the horizon",
       %{notebook: notebook, tasks: tasks} do
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    start = Position.start()

    first =
      hold_open_after(tasks, fn -> write_note_and_transaction_id(notebook) end)

    assert_receive {:held_open, first_pid, first_transaction_id}

    {:ok, _second_published} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([second_event]))}
        end)
      end)

    {events, horizon} =
      Fixture.outside_sandbox(tasks, fn -> Feed.list_after(start, @read_limit) end)

    send(first_pid, :commit)
    {:ok, _first_transaction_id} = Task.await(first)

    assert Enum.filter(events, &(&1.payload["notebook"] == notebook)) == []
    assert {:held_back, xmin} = horizon
    assert xmin <= first_transaction_id
  end

  # A position is below the horizon whenever this database served it, but
  # a reader can hold one at or past it: one in the oldest open
  # transaction, or one a client sends from past the outbox's end. The
  # probe for held-back rows still counts only committed rows past the
  # position itself, never those at or before it.
  test "a read from a position at or past the horizon is held back only by committed rows past that position",
       %{notebook: notebook, tasks: tasks} do
    events = [wire_event(notebook), wire_event(notebook)]

    first =
      hold_open_after(tasks, fn -> write_note_and_transaction_id(notebook) end)

    assert_receive {:held_open, first_pid, first_transaction_id}

    {:ok, [second_first, second_last]} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned(events))}
        end)
      end)

    horizons =
      Fixture.outside_sandbox(tasks, fn ->
        for position <- [
              %Position{transaction_id: first_transaction_id, sequence: 0},
              Position.of(second_first),
              Position.of(second_last)
            ] do
          {[], horizon} = Feed.list_after(position, @read_limit)
          horizon
        end
      end)

    send(first_pid, :commit)
    {:ok, _first_transaction_id} = Task.await(first)

    assert [{:held_back, _in_open}, {:held_back, _past_horizon}, :clear] = horizons
  end

  # A transaction left open (a session idle in a transaction, a forgotten
  # prepared transaction) holds the stream back while it keeps sending
  # keep-alives and looks healthy: past a threshold, the stream says so,
  # once per stall, and emits a telemetry event.
  test "the stream warns once, with its position and the horizon, when the horizon holds it back past the threshold",
       %{notebook: notebook, tasks: tasks, test: test} do
    held_back_warning_after = 100
    poll_interval = 20
    # Many polls past the threshold: a stream that warned on each would
    # have warned again within them.
    quiet_after_warning = poll_interval * 10
    held_back_event = [:server, :domain_events, :stream, :held_back]
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    after_position = Fixture.outside_sandbox(tasks, &Feed.last_position/0)
    expected_position = StreamPosition.event_id(after_position)

    first =
      hold_open_after(tasks, fn -> write_note_and_transaction_id(notebook) end)

    assert_receive {:held_open, first_pid, first_transaction_id}

    {:ok, _second_published} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok,
           Outbox.append(
             Server.DomainEventsFixture.versioned([
               NoteWritten.new(notebook, 2, "Bring the stove")
             ])
           )}
        end)
      end)

    {warned, log} =
      with_log(fn ->
        _stream =
          start_stream(tasks, after_position,
            pubsub: test,
            poll_interval: poll_interval,
            keep_alive_interval: 60_000,
            held_back_warning_after: held_back_warning_after
          )

        assert_receive {^held_back_event, ^telemetry_ref, measurements, metadata}, @horizon_wait

        refute_receive {^held_back_event, ^telemetry_ref, _measurements, _metadata},
                       quiet_after_warning

        {measurements, metadata}
      end)

    send(first_pid, :commit)
    {:ok, _first_transaction_id} = Task.await(first)

    assert {%{duration: duration}, %{position: ^expected_position, xmin: xmin}} = warned
    assert duration >= held_back_warning_after
    assert xmin <= first_transaction_id

    assert log =~
             "domain event stream after position #{expected_position} has been held back " <>
               "for #{duration} ms by the visibility horizon, transaction #{xmin}: committed " <>
               "domain events past it wait for that transaction"
  end

  # Under load, almost every read finds committed rows behind some young
  # transaction, a different one each time: the horizon moves, and
  # nothing is stuck. A stall is one transaction holding the stream back,
  # so a new horizon starts a new stall, and its clock.
  test "the stream does not warn when the horizon moves on before the threshold, however long it has been held back in all",
       %{notebook: notebook, tasks: tasks, test: test} do
    held_back_warning_after = 400
    poll_interval = 20
    # Past the threshold from the first stall's start, short of it from
    # the second's.
    first_stall_for = div(held_back_warning_after, 2)
    second_stall_for = held_back_warning_after - 4 * poll_interval
    held_back_event = [:server, :domain_events, :stream, :held_back]
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    after_position = Fixture.outside_sandbox(tasks, &Feed.last_position/0)

    first = hold_open_after(tasks, fn -> Fixture.write_note(notebook, "Bring the tent") end)
    assert_receive {:held_open, first_pid, _first_note_id}
    second = hold_open_after(tasks, fn -> Fixture.write_note(notebook, "Bring the map") end)
    assert_receive {:held_open, second_pid, _second_note_id}

    {:ok, _published} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([wire_event(notebook)]))}
        end)
      end)

    _stream =
      start_stream(tasks, after_position,
        pubsub: test,
        poll_interval: poll_interval,
        keep_alive_interval: 60_000,
        held_back_warning_after: held_back_warning_after
      )

    # The first transaction holds the stream back, then ends while the
    # second one holds it back on its own.
    Process.sleep(first_stall_for)
    send(first_pid, :commit)
    {:ok, _first_note_id} = Task.await(first)

    refute_receive {^held_back_event, ^telemetry_ref, _measurements, _metadata},
                   second_stall_for

    send(second_pid, :commit)
    {:ok, _second_note_id} = Task.await(second)
  end

  # After a stall it warned about, the stream must still warn about the
  # next one: a session left idle in a transaction can hold it back right
  # after another transaction did.
  test "the stream warns again when a younger transaction holds it back after a stall it warned about",
       %{notebook: notebook, tasks: tasks, test: test} do
    held_back_warning_after = 100
    poll_interval = 20
    held_back_event = [:server, :domain_events, :stream, :held_back]
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    after_position = Fixture.outside_sandbox(tasks, &Feed.last_position/0)

    first = hold_open_after(tasks, fn -> write_note_and_transaction_id(notebook) end)
    assert_receive {:held_open, first_pid, first_transaction_id}
    second = hold_open_after(tasks, fn -> write_note_and_transaction_id(notebook) end)
    assert_receive {:held_open, second_pid, second_transaction_id}

    {:ok, _published} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([wire_event(notebook)]))}
        end)
      end)

    {{first_metadata, second_metadata}, log} =
      with_log(fn ->
        _stream =
          start_stream(tasks, after_position,
            pubsub: test,
            poll_interval: poll_interval,
            keep_alive_interval: 60_000,
            held_back_warning_after: held_back_warning_after
          )

        assert_receive {^held_back_event, ^telemetry_ref, _first_measurements, first_metadata},
                       @horizon_wait

        send(first_pid, :commit)
        {:ok, _first_transaction_id} = Task.await(first)

        assert_receive {^held_back_event, ^telemetry_ref, _second_measurements, second_metadata},
                       @horizon_wait

        send(second_pid, :commit)
        {:ok, _second_transaction_id} = Task.await(second)
        {first_metadata, second_metadata}
      end)

    assert first_metadata.xmin <= first_transaction_id
    assert first_metadata.xmin < second_metadata.xmin
    assert second_metadata.xmin <= second_transaction_id

    for %{xmin: xmin} <- [first_metadata, second_metadata] do
      assert log =~
               ~r/\[warning\] domain event stream after position \S+ has been held back for \d+ ms by the visibility horizon, transaction #{xmin}:/
    end
  end

  # A stall the stream warned about ends when its transaction does, even
  # if a younger one holds the stream back right after: the log says how
  # long the first stall lasted, before any warning about the next.
  test "the stream logs at info when the transaction of a stall it warned about ends while a younger one holds it back",
       %{notebook: notebook, tasks: tasks, test: test} do
    held_back_warning_after = 100
    poll_interval = 20
    held_back_event = [:server, :domain_events, :stream, :held_back]
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
    after_position = Fixture.outside_sandbox(tasks, &Feed.last_position/0)
    expected_position = StreamPosition.event_id(after_position)

    first = hold_open_after(tasks, fn -> Fixture.write_note(notebook, "Bring the tent") end)
    assert_receive {:held_open, first_pid, _first_note_id}
    second = hold_open_after(tasks, fn -> Fixture.write_note(notebook, "Bring the map") end)
    assert_receive {:held_open, second_pid, _second_note_id}

    {:ok, _published} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([wire_event(notebook)]))}
        end)
      end)

    {first_metadata, log} =
      with_log([level: :info], fn ->
        _stream =
          start_stream(tasks, after_position,
            pubsub: test,
            poll_interval: poll_interval,
            keep_alive_interval: 60_000,
            held_back_warning_after: held_back_warning_after
          )

        assert_receive {^held_back_event, ^telemetry_ref, _first_measurements, first_metadata},
                       @horizon_wait

        send(first_pid, :commit)
        {:ok, _first_note_id} = Task.await(first)

        # Logged by the read that found the younger horizon, before the
        # warning about it.
        assert_receive {^held_back_event, ^telemetry_ref, _second_measurements, _second_metadata},
                       @horizon_wait

        first_metadata
      end)

    send(second_pid, :commit)
    {:ok, _second_note_id} = Task.await(second)

    assert log =~
             ~r/\[info\] domain event stream is no longer held back by the visibility horizon, after \d+ ms, at position #{expected_position}: transaction #{first_metadata.xmin}, which held it back, has ended/
  end

  # The warning of a stall needs its end, so the log shows how long the
  # stream was held back in all.
  test "the stream logs at info when a stall it warned about clears, and how long it lasted",
       %{notebook: notebook, tasks: tasks, test: test} do
    held_back_warning_after = 100
    poll_interval = 20
    held_back_event = [:server, :domain_events, :stream, :held_back]
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
    after_position = Fixture.outside_sandbox(tasks, &Feed.last_position/0)
    spy = ChunkSpy.new()

    first =
      hold_open_after(tasks, fn -> Fixture.write_note(notebook, "Bring the tent") end)

    assert_receive {:held_open, first_pid, _note_id}

    {:ok, [second_published]} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([wire_event(notebook)]))}
        end)
      end)

    expected_position = StreamPosition.event_id(Position.of(second_published))

    log =
      capture_log([level: :info], fn ->
        stream =
          start_stream(tasks, after_position,
            spy: spy,
            pubsub: test,
            poll_interval: poll_interval,
            keep_alive_interval: poll_interval * 5,
            held_back_warning_after: held_back_warning_after
          )

        assert_receive {^held_back_event, ^telemetry_ref, _measurements, _metadata}, @horizon_wait
        send(first_pid, :commit)
        {:ok, _note_id} = Task.await(first)
        [_second_message] = stream_messages(notebook, 1, @horizon_wait)
        # The stream logs once its read has sent the rows: closing the
        # client ends it at its next write, so its log is complete.
        :ok = ChunkSpy.close(spy)
        Task.await(stream, @horizon_wait)
      end)

    assert log =~
             ~r/\[info\] domain event stream is no longer held back by the visibility horizon, after \d+ ms, at position #{expected_position}/
  end

  # The same guarantee, end to end: the stream withholds the younger
  # transaction's domain event while the older one is open, then sends both, the
  # older first, each with its position as id.
  test "the stream sends a younger transaction's domain event only once an older one has committed, after it",
       %{notebook: notebook, tasks: tasks, test: test} do
    first_event = wire_event(notebook)
    second_event = wire_event(notebook)
    poll_interval = 20
    # Many polls: a stream that did not wait for the horizon sends the
    # younger domain event within the first of them.
    withheld_for = poll_interval * 10
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    spy = ChunkSpy.new()

    _stream =
      start_stream(tasks, Position.start(),
        spy: spy,
        pubsub: test,
        poll_interval: poll_interval,
        keep_alive_interval: 60_000
      )

    first =
      hold_open_after(tasks, fn ->
        Outbox.append(Server.DomainEventsFixture.versioned([first_event]))
      end)

    assert_receive {:held_open, first_pid, [first_published]}

    {:ok, [second_published]} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([second_event]))}
        end)
      end)

    withheld = stream_messages(notebook, 1, withheld_for)

    send(first_pid, :commit)
    {:ok, _first_published} = Task.await(first)
    sent = stream_messages(notebook, 2, @horizon_wait)

    assert withheld == []

    assert Enum.map(sent, &{&1["id"], JSON.decode!(&1["data"])["id"]}) == [
             {StreamPosition.event_id(Position.of(first_published)), first_published.event_id},
             {StreamPosition.event_id(Position.of(second_published)), second_published.event_id}
           ]
  end

  # Any write transaction that overlaps a commit holds the committed rows
  # back, and when it ends nothing wakes the stream if it recorded no
  # domain event. The stream reads again soon while held back, rather than wait
  # for the poll.
  # Its warning is the signal that the stream has read, not what the test
  # checks, so the line is captured rather than printed.
  @tag :capture_log
  test "the stream sends a row held back by a short older transaction soon after it ends, with no wake-up",
       %{notebook: notebook, tasks: tasks, test: test} do
    # Long enough that only the retry can explain a prompt send.
    poll_interval = 30_000
    sent_within = 2_000
    held_back_event = [:server, :domain_events, :stream, :held_back]
    # Nothing announces on this PubSub: the stream is never woken.
    _pubsub = start_supervised!({Phoenix.PubSub, name: test})
    telemetry_ref = :telemetry_test.attach_event_handlers(self(), [held_back_event])
    on_exit(fn -> :telemetry.detach(telemetry_ref) end)
    after_position = Fixture.outside_sandbox(tasks, &Feed.last_position/0)
    spy = ChunkSpy.new()

    first = hold_open_after(tasks, fn -> Fixture.write_note(notebook, "Bring the tent") end)
    assert_receive {:held_open, first_pid, _note_id}

    {:ok, [published]} =
      Fixture.outside_sandbox(tasks, fn ->
        Repo.transact(fn ->
          {:ok, Outbox.append(Server.DomainEventsFixture.versioned([wire_event(notebook)]))}
        end)
      end)

    _stream =
      start_stream(tasks, after_position,
        spy: spy,
        pubsub: test,
        poll_interval: poll_interval,
        keep_alive_interval: 60_000,
        # Warns on the first read held back, which tells the test that the
        # stream has read while the older transaction was open.
        held_back_warning_after: 0
      )

    assert_receive {^held_back_event, ^telemetry_ref, _measurements, _metadata}, @horizon_wait
    send(first_pid, :commit)
    {:ok, _note_id} = Task.await(first)
    sent = stream_messages(notebook, 1, sent_within)

    assert Enum.map(sent, & &1["id"]) == [StreamPosition.event_id(Position.of(published))]
  end

  # Serves the stream outside the sandbox, in a task, on a conn whose
  # ChunkSpy (`:spy`, a new one by default, reporting to the caller) gets its
  # chunks; the other options go to DomainEventStream.serve/3.
  defp start_stream(tasks, after_position, opts) do
    {spy, serve_opts} = Keyword.pop_lazy(opts, :spy, &ChunkSpy.new/0)

    Task.Supervisor.async_nolink(tasks, fn ->
      Sandbox.unboxed_run(Repo, fn ->
        spy
        |> ChunkSpy.conn("/api/domain-events")
        |> DomainEventStream.serve(after_position, serve_opts)
      end)
    end)
  end

  # Writes a note, so the transaction holds an ID, and returns that ID.
  defp write_note_and_transaction_id(notebook) do
    _note_id = Fixture.write_note(notebook, "Bring the tent")
    %{rows: [[transaction_id]]} = Repo.query!("SELECT pg_current_xact_id()")
    transaction_id
  end

  defp wire_event(notebook),
    do:
      WireEvent.new("RosterChanged", %{
        "event_id" => Ecto.UUID.generate(),
        "notebook" => notebook
      })

  # The stream's messages about the notebook, until `count` of them arrived
  # or `wait` milliseconds passed without one.
  defp stream_messages(notebook, count, wait, buffer \\ "", kept \\ []) do
    receive do
      {:chunk_spy, :chunk, data} ->
        {messages, rest} = Sse.parse(buffer <> data)
        kept = kept ++ Enum.filter(messages, &about_notebook?(&1, notebook))

        if length(kept) >= count,
          do: kept,
          else: stream_messages(notebook, count, wait, rest, kept)
    after
      wait -> kept
    end
  end

  defp about_notebook?(%{"data" => data}, notebook),
    do: JSON.decode!(data)["data"]["notebook"] == notebook

  defp about_notebook?(_message, _notebook), do: false

  # The notebook's domain events a reader outside the sandbox gets after
  # `position`.
  defp read_notebook(tasks, notebook, position) do
    {events, _horizon} =
      Fixture.outside_sandbox(tasks, fn -> Feed.list_after(position, @read_limit) end)

    Enum.filter(events, &(&1.payload["notebook"] == notebook))
  end

  # Every transaction still open on the Postgres cluster, from any database
  # (another checkout's test run, a psql session), holds the reader back.
  # So once the test's own transactions have committed, it reads until the
  # expected domain events show up, within a deadline. This polls, and sleeps
  # between reads, on purpose: the horizon moves when transactions the test
  # does not own end, and nothing signals that, so there is no message or
  # process state to wait on instead. Ordering between the test's own
  # transactions never relies on it.
  defp await_notebook_events(tasks, notebook, position, count, waited \\ 0) do
    events = read_notebook(tasks, notebook, position)

    cond do
      length(events) >= count ->
        events

      waited >= @horizon_wait ->
        flunk(
          "read #{length(events)} of the #{count} events expected within #{@horizon_wait} ms. " <>
            "Is a transaction open on the same Postgres cluster, such as a psql session idle " <>
            "in a transaction or another checkout's test run? It holds the visibility " <>
            "horizon back until it ends: see pg_stat_activity and pg_prepared_xacts"
        )

      true ->
        Process.sleep(@horizon_poll)
        await_notebook_events(tasks, notebook, position, count, waited + @horizon_poll)
    end
  end

  # Runs `work` in a transaction of its own, outside the sandbox, reports
  # {:held_open, pid, result} to the caller once it has run, and commits
  # only when that pid is sent :commit.
  defp hold_open_after(tasks, work) do
    test_pid = self()

    Task.Supervisor.async(tasks, fn ->
      Sandbox.unboxed_run(Repo, fn -> transact_held_open(work, test_pid) end)
    end)
  end

  defp transact_held_open(work, test_pid) do
    Repo.transact(fn ->
      result = work.()
      send(test_pid, {:held_open, self(), result})

      receive do
        :commit -> {:ok, result}
      end
    end)
  end
end
