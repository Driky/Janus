defmodule Server.DomainEventsFixture do
  @moduledoc """
  A tiny command for the `Server.DomainEvents` tests: it writes notes to a
  notebook, a table the test creates, and records a `NoteWritten` domain
  event for each note. No production migration exists for it.

  Every notebook has a name of its own, and the domain events carry it, so a
  test only ever reads its own notes and outbox rows, even beside tests that
  really commit.
  """

  # Test support, so its checks are off like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEventsFixture.NoteWritten
  alias Server.Repo

  @doc "Creates an empty notebook table and returns its name."
  @spec create_notebook!() :: String.t()
  def create_notebook! do
    notebook = "notebook_#{System.unique_integer([:positive])}"

    _created =
      Repo.query!(
        "CREATE TABLE #{notebook} (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, body text NOT NULL)"
      )

    notebook
  end

  @doc """
  Drops the notebook and deletes its domain events from the outbox, for the
  tests that commit outside the SQL sandbox.
  """
  @spec drop_notebook!(String.t()) :: :ok
  def drop_notebook!(notebook) do
    _deleted =
      Repo.query!("DELETE FROM domain_events.outbox WHERE payload->>'notebook' = $1", [notebook])

    _dropped = Repo.query!("DROP TABLE IF EXISTS #{notebook}")
    :ok
  end

  @doc """
  Runs `fun` in a task of `supervisor` on a connection of its own, outside
  the SQL sandbox, so it only sees what other transactions have committed.
  A task of its own keeps it apart from any transaction the calling process
  has open.
  """
  @spec outside_sandbox(Supervisor.supervisor(), (-> result)) :: result when result: term()
  def outside_sandbox(supervisor, fun) do
    supervisor
    |> Task.Supervisor.async(fn -> Sandbox.unboxed_run(Repo, fun) end)
    |> Task.await()
  end

  @doc """
  The fixture command: work for `Server.DomainEvents.transact/2` that writes
  one note per body and records a `NoteWritten` domain event for each, in
  order.
  """
  @spec write_notes(String.t(), [String.t()]) :: (-> {:ok, [pos_integer()], [NoteWritten.t()]})
  def write_notes(notebook, bodies) do
    fn ->
      events = for body <- bodies, do: NoteWritten.new(notebook, write_note(notebook, body), body)
      {:ok, Enum.map(events, & &1.note_id), events}
    end
  end

  @doc "Writes a note and returns its ID."
  @spec write_note(String.t(), String.t()) :: pos_integer()
  def write_note(notebook, body) do
    %{rows: [[note_id]]} =
      Repo.query!("INSERT INTO #{notebook} (body) VALUES ($1) RETURNING id", [body])

    note_id
  end

  @doc "The bodies of the notebook's notes, in the order they were written."
  @spec notes(String.t()) :: [String.t()]
  def notes(notebook) do
    %{rows: rows} = Repo.query!("SELECT body FROM #{notebook} ORDER BY id")
    Enum.map(rows, fn [body] -> body end)
  end

  @doc "The outbox rows of the notebook's domain events, in sequence order."
  @spec outbox(String.t()) :: [%{event_id: String.t(), type: String.t(), payload: map()}]
  def outbox(notebook) do
    %{rows: rows} =
      Repo.query!(
        "SELECT event_id::text, type, payload FROM domain_events.outbox " <>
          "WHERE payload->>'notebook' = $1 ORDER BY sequence",
        [notebook]
      )

    Enum.map(rows, fn [event_id, type, payload] ->
      %{event_id: event_id, type: type, payload: payload}
    end)
  end
end
