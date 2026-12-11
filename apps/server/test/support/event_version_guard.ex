defmodule Server.EventVersionGuard do
  @moduledoc """
  The guard that keeps a command from forgetting the Event version: every
  test of `Server.DataCase` and `ServerWeb.ConnCase` ends by checking, in
  its own sandbox, that each Event's version on its row equals the highest
  Event version among its outbox rows (0 when it has none), and that its
  outbox rows' versions are exactly 1 up to that highest, each once
  (distinct, and as many as the highest: within a test's sandbox no
  retention deletes a row), and fails naming the Events that break it. A
  command that records a domain event about an Event without advancing
  the Event's version, or by another count, fails the test that runs it,
  and so does one that advances it by more than it records while its last
  domain event still takes the new version, which leaves a version
  missing for good.

  A test that breaks it on purpose opts out with a tag named for what it
  does: `:writes_past_the_event_version`, for one that records or changes
  Event versions past the repositories, or `:takes_a_table_away`, for one
  that renames the outbox or the events table in its transaction, after
  which the check cannot read them.
  """

  # Test support, so its checks are off like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.Repo

  @opt_out_tags [:writes_past_the_event_version, :takes_a_table_away]

  @breaking """
  SELECT events.id::text, events.version, max(outbox.event_version),
    count(outbox.event_version), count(DISTINCT outbox.event_version)
  FROM event_planning.events AS events
  LEFT JOIN domain_events.outbox AS outbox ON outbox.payload->>'event_id' = events.id::text
  GROUP BY events.id, events.version
  HAVING events.version <> coalesce(max(outbox.event_version), 0)
    OR count(outbox.event_version) <> count(DISTINCT outbox.event_version)
    OR count(outbox.event_version) <> coalesce(max(outbox.event_version), 0)
  ORDER BY events.id
  """

  @doc """
  Checks the Event versions the calling process's connection sees, and
  fails with an `ExUnit.AssertionError` naming each Event that breaks them.
  """
  @spec check!() :: :ok
  def check! do
    case Repo.query!(@breaking).rows do
      [] ->
        :ok

      breaking ->
        raise ExUnit.AssertionError,
          message:
            "the Event version is broken: each Event's version on its row must equal the " <>
              "highest Event version of its outbox rows, which must be exactly 1 up to that " <>
              "highest, each once. A command " <>
              "that records domain events about an Event advances its version by one per " <>
              "domain event (see Server.EventPlanning.Infrastructure.EventVersions):\n" <>
              Enum.map_join(breaking, "\n", &describe/1)
    end
  end

  @doc """
  Registers the check to run once the test ends, before the sandbox owner
  `owner` stops, on its connection, unless the test opted out. Call it
  right after the sandbox owner's own `on_exit/1`, since `on_exit/1`
  callbacks run in reverse order.
  """
  @spec register(pid(), map()) :: :ok
  def register(owner, tags) do
    if not Enum.any?(@opt_out_tags, &Map.get(tags, &1, false)) do
      ExUnit.Callbacks.on_exit(fn -> check_on(owner) end)
    end

    :ok
  end

  # A test whose sandbox connection was lost (a process killed while it
  # ran a query on it disconnects it) has had its transaction rolled back
  # with everything it wrote: there is nothing left to check. The pool may
  # notice the loss only once this check is allowed on the connection,
  # refusing the ownership, or only once the check's query checks it out,
  # finding the connection's holder gone (an exit, not an exception).
  defp check_on(owner) do
    case Sandbox.allow(Repo, owner, self()) do
      :not_found -> :ok
      _allowed -> check!()
    end
  rescue
    DBConnection.OwnershipError -> :ok
  catch
    :exit, {_reason, {DBConnection.Holder, :checkout, _arguments}} -> :ok
  end

  defp describe([event_id, version, highest, count, distinct]) do
    "- Event #{event_id}: version #{version} on its row, #{highest || 0} the highest of its " <>
      "outbox rows (#{count} rows, #{distinct} distinct versions)"
  end
end
