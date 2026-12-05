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
    notebook = Fixture.outside_sandbox(&Fixture.create_notebook!/0)
    on_exit(fn -> Fixture.outside_sandbox(fn -> Fixture.drop_notebook!(notebook) end) end)
    %{notebook: notebook}
  end

  test "dispatches each event to its handlers once the command has committed", %{
    notebook: notebook
  } do
    body = "Bring the tent"
    expected_type = "NoteWritten"
    test_pid = self()

    # Reads from another connection, which only sees committed rows.
    spy = fn published ->
      committed =
        Fixture.outside_sandbox(fn -> {Fixture.notes(notebook), Fixture.outbox(notebook)} end)

      send(test_pid, {:handled, published, committed})
      :ok
    end

    bus = Bus.on(Bus.new(), NoteWritten, :spy, spy)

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

  # An SSE reader that resumes after sequence N must never meet a lower
  # number committed later, or it skips that event for good. These two
  # transactions call Outbox.append/1 directly, because transact/2 commits
  # right after it appends and the test needs the first one held open.
  test "an append waits for an earlier appending transaction to commit, then gets a higher sequence",
       %{notebook: notebook} do
    test_pid = self()
    first_event = NoteWritten.new(notebook, 1, "Bring the tent")
    second_event = NoteWritten.new(notebook, 2, "Bring the stove")
    wait_for_second = 200

    first =
      Task.async(fn ->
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
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.transact(fn ->
            [published] = Outbox.append([second_event])
            send(test_pid, :second_appended)
            {:ok, published.sequence}
          end)
        end)
      end)

    refute_receive :second_appended, wait_for_second
    assert Fixture.outside_sandbox(&waiting_advisory_locks/0) == 1

    send(first.pid, :commit)
    {:ok, first_sequence} = Task.await(first)
    {:ok, second_sequence} = Task.await(second)

    assert second_sequence > first_sequence
  end

  defp waiting_advisory_locks do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted")

    count
  end
end
