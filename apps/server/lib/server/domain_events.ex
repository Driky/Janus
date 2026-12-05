defmodule Server.DomainEvents do
  @moduledoc """
  Records the domain events of a command in the outbox, in the same
  transaction as the command's state change.

  A platform boundary beside `Server.Repo`, not a bounded context. A context
  lists it in its root's `deps`, so its Infrastructure layer can run its
  commands through `transact/2` and implement `Server.DomainEvents.Contract`
  for its events.
  """

  use Boundary, deps: [Server.Repo], exports: [Contract, Published]

  alias Server.DomainEvents.{Bus, Outbox, Published}
  alias Server.Repo

  # Started by Server.Application.
  @task_supervisor Server.DomainEvents.TaskSupervisor

  @typedoc "A command's work: its result and the domain events it recorded, or a business error."
  @type work(result, reason) :: (-> {:ok, result, [struct()]} | {:error, reason})

  @doc """
  Runs `work` in one transaction and appends one outbox row per event it
  returns, in list order, before the transaction commits. When `work`
  returns `{:error, reason}`, the transaction rolls back, nothing is
  dispatched and `transact/2` returns `{:error, reason}`. When it raises,
  throws or exits, the transaction rolls back, nothing is dispatched and the
  failure goes on to the caller: that is a bug, not a business error.

  It raises `ArgumentError` when called inside a transaction: the outer
  transaction could still roll back after the handlers ran, so "after
  commit" would not hold. (The SQL sandbox of the tests wraps each test in a
  transaction of its own that `Repo.in_transaction?/0` does not report.) Once it has
  committed, dispatches the published events to the in-process handlers,
  and returns them too, so the command can use their identity (the event
  IDs, for example).

  Options:

    * `:bus`: the `Server.DomainEvents.Bus` to dispatch to.
  """
  @spec transact(work(result, reason), keyword()) ::
          {:ok, result, [Published.t()]} | {:error, reason}
        when result: term(), reason: term()
  def transact(work, opts \\ []) when is_function(work, 0) do
    if Repo.in_transaction?() do
      raise ArgumentError,
            "Server.DomainEvents.transact/2 cannot run inside a transaction: the outer " <>
              "transaction could still roll back after the events were dispatched"
    end

    bus = Keyword.get_lazy(opts, :bus, fn -> Bus.new(@task_supervisor) end)

    case Repo.transact(fn -> record(work) end) do
      {:ok, {result, published}} ->
        :ok = Bus.dispatch(bus, published)
        {:ok, result, published}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Repo.transact/1 rolls back when this returns {:error, reason}.
  defp record(work) do
    case work.() do
      {:ok, result, events} -> {:ok, {result, Outbox.append(events)}}
      {:error, reason} -> {:error, reason}
    end
  end
end
