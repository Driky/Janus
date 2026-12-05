defmodule Server.DomainEventsCommitTest do
  # These tests commit for real, outside the SQL sandbox, because what they
  # show depends on a real commit. Each one drops its notebook and deletes its
  # outbox rows afterwards.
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
end
