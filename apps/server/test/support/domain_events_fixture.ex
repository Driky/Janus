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
  alias Server.DomainEvents.{Contract, Outbox, Position, VersionedDomainEvent}
  alias Server.DomainEventsFixture.{NoteWritten, WireEvent}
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

  @doc """
  Records one `RosterChanged` about the Event `gathering_id` in the outbox
  with the Event version `event_version`, whatever versions its outbox
  holds, and returns its position: the outbox's order then differs from
  the versions'.
  """
  @spec record_version!(Ecto.UUID.t(), pos_integer()) :: Position.t()
  def record_version!(gathering_id, event_version) do
    event =
      VersionedDomainEvent.new(
        WireEvent.new("RosterChanged", %{"event_id" => gathering_id}),
        event_version
      )

    {:ok, [published]} = Repo.transact(fn -> {:ok, Outbox.append([event])} end)
    Position.of(published)
  end

  @doc """
  `domain_events` as a command hands them to the outbox: each about an
  Event (its payload names an `event_id`) paired with the next Event
  version of that Event, after the highest its outbox rows carry, as a
  command that advanced the Event's version would pair it; the others as
  they are, as are those that come with their version already. The
  fixture's Events have no row of their own, so their version is the
  outbox's alone.
  """
  @spec versioned([struct()]) :: [struct()]
  def versioned(domain_events) do
    {versioned, _next} =
      Enum.map_reduce(domain_events, %{}, fn
        %VersionedDomainEvent{} = versioned, next ->
          {versioned, next}

        domain_event, next ->
          version_of(domain_event, next)
      end)

    versioned
  end

  # Version given already: the test chose it, such as to put a domain event
  # before one of a lower version.
  defp version_of(domain_event, next) do
    case about_event(domain_event) do
      nil ->
        {domain_event, next}

      event_id ->
        version = Map.get_lazy(next, event_id, fn -> highest_version(event_id) + 1 end)

        {VersionedDomainEvent.new(domain_event, version), Map.put(next, event_id, version + 1)}
    end
  end

  defp about_event(domain_event) do
    payload = Contract.payload(domain_event)
    # Kept as the outbox's check reads it, payload->>'event_id': a
    # payload's event_id that is no UUID still names an Event there.
    case Map.get(payload, :event_id, Map.get(payload, "event_id")) do
      nil -> nil
      event_id when is_binary(event_id) -> event_id
      event_id -> JSON.encode!(event_id)
    end
  end

  defp highest_version(event_id) do
    %{rows: [[highest]]} =
      Repo.query!(
        "SELECT coalesce(max(event_version), 0) FROM domain_events.outbox " <>
          "WHERE payload->>'event_id' = $1",
        [to_string(event_id)]
      )

    highest
  end
end
