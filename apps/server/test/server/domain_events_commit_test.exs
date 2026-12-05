defmodule Server.DomainEventsCommitTest do
  # These tests commit for real, outside the SQL sandbox, because what they
  # show depends on a real commit. Each one drops its notebook and deletes its
  # outbox rows afterwards. They run alone (async: false) so no sandboxed
  # test holds the outbox lock meanwhile.
  use Server.DataCase, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEvents
  alias Server.DomainEvents.{Bus, Outbox, Published}
  alias Server.DomainEventsFixture, as: Fixture
  alias Server.DomainEventsFixture.NoteWritten

  setup do
    tasks = start_supervised!(Task.Supervisor)
    notebook = Fixture.outside_sandbox(tasks, &Fixture.create_notebook!/0)

    # on_exit runs in a process of its own, after the test's supervised
    # processes have stopped; it holds no sandbox connection to keep apart.
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> Fixture.drop_notebook!(notebook) end) end)
    %{notebook: notebook, tasks: tasks}
  end

  test "dispatches each event to its handlers once the command has committed", %{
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

  # An SSE reader that resumes after sequence N must never meet a lower
  # number committed later, or it skips that event for good. These two
  # transactions call Outbox.append/1 directly, because transact/2 commits
  # right after it appends and the test needs the first one held open.
  test "an append waits for an earlier appending transaction to commit, then gets a higher sequence",
       %{notebook: notebook, tasks: tasks} do
    test_pid = self()
    first_event = NoteWritten.new(notebook, 1, "Bring the tent")
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    lock_wait_limit = 5_000

    first =
      Task.Supervisor.async(tasks, fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.transact(fn ->
            [published] = Outbox.append([first_event])
            send(test_pid, :first_appended)

            receive do
              :commit -> {:ok, published.sequence}
            end
          end)
        end)
      end)

    assert_receive :first_appended

    second =
      Task.Supervisor.async(tasks, fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.transact(fn ->
            [published] = Outbox.append([second_event])
            send(test_pid, :second_appended)
            {:ok, published.sequence}
          end)
        end)
      end)

    assert await_append_lock_waiter(tasks, lock_wait_limit) == :one_waiting
    refute_received :second_appended

    send(first.pid, :commit)
    {:ok, first_sequence} = Task.await(first)
    {:ok, second_sequence} = Task.await(second)

    assert second_sequence > first_sequence
  end

  # Two commands that record events must not take turns: a transaction that
  # has appended and is still open must not hold up another one's append
  # or commit.
  test "an append commits while another appending transaction is still open",
       %{notebook: notebook, tasks: tasks} do
    first_event = NoteWritten.new(notebook, 1, "Bring the tent")
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    # Far longer than an insert and a commit take, far shorter than the
    # wait of an append that queues behind the open transaction.
    commit_limit = 2_000

    first = hold_open_after(tasks, fn -> Outbox.append([first_event]) end)
    assert_receive {:held_open, first_pid, _first_published}

    second =
      Task.Supervisor.async(tasks, fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.transact(fn -> {:ok, Outbox.append([second_event])} end)
        end)
      end)

    second_result = Task.yield(second, commit_limit)

    send(first_pid, :commit)
    {:ok, _first_published} = Task.await(first)
    _second_result = second_result || Task.await(second)

    assert {:ok, {:ok, [%Published{}]}} = second_result
  end

  # Runs `work` in a transaction of its own, outside the sandbox, reports
  # {:held_open, pid, result} to the caller once it has run, and commits
  # only when that pid is sent :commit.
  defp hold_open_after(tasks, work) do
    test_pid = self()

    Task.Supervisor.async(tasks, fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Repo.transact(fn ->
          result = work.()
          send(test_pid, {:held_open, self(), result})

          receive do
            :commit -> {:ok, result}
          end
        end)
      end)
    end)
  end

  # Outbox's append lock key. Postgres shows a bigint advisory lock key as
  # its high 32 bits in classid and its low 32 bits in objid, with objsubid 1.
  @append_lock_key 0x6F7574626F78
  @lock_poll_interval 10

  # Nothing sends a message when the second append starts waiting on the
  # lock, so this polls pg_locks, up to `remaining` milliseconds.
  defp await_append_lock_waiter(tasks, remaining) do
    case Fixture.outside_sandbox(tasks, &append_lock_waiters/0) do
      0 when remaining > 0 ->
        Process.sleep(@lock_poll_interval)
        await_append_lock_waiter(tasks, remaining - @lock_poll_interval)

      1 ->
        :one_waiting

      count ->
        {:waiting, count}
    end
  end

  # Only this database's waiters on the append lock: every checkout shares
  # one Postgres, and other test runs may wait on their own outbox lock.
  defp append_lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        """
        SELECT count(*) FROM pg_locks
        WHERE locktype = 'advisory' AND NOT granted
          AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
          AND classid = ($1::bigint >> 32)::oid
          AND objid = ($1::bigint & 4294967295)::oid
          AND objsubid = 1
        """,
        [@append_lock_key]
      )

    count
  end
end
