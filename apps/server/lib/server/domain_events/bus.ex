defmodule Server.DomainEvents.Bus do
  @moduledoc """
  Dispatches published events to the in-process handlers registered for
  their domain event's module, once the command has committed.

  Every handler runs in a task of its own under a `Task.Supervisor`, so it
  is its own failure domain: a raise, throw or exit inside it, an
  `{:error, reason}` return, any other return but `:ok`, or running past
  the timeout counts as a failure, and the other handlers run all the
  same. Up to `:max_concurrency` handlers of a dispatch run at once; the
  others wait for a slot, and each one's timeout starts when it does. So
  a dispatch of `n` deliveries takes at most `ceil(n / max_concurrency)`
  timeouts, and the command waits for it that long plus a grace at most:
  past that, it reports the dispatch as failed and returns, while the
  dispatch carries on. Handlers run in no particular order, so two steps that must run in sequence belong
  in one handler. A handler failure never fails the command, which has
  already committed. Each failure is logged with the handler's name, the
  event's type, ID and sequence, and emits the
  `[:server, :domain_events, :handler, :failure]` telemetry event with the
  same metadata.

  The dispatch itself runs in a dispatcher process the command's process
  monitors. If it cannot run at all (the bus's `Task.Supervisor` is down,
  for example), the command still returns its result: the failure is
  logged with the type, ID and sequence of every event whose handlers may
  not have run, and emits the `[:server, :domain_events, :dispatch, :failure]`
  telemetry event with those events. The dispatcher reports a failure it
  meets itself, so it is reported even once the command's process is
  gone; the command's process reports a dispatcher killed from outside.

  ## Best effort

  The outbox row is the durable record of an event; a handler is not.

    * If the node dies between the commit and the end of the dispatch
      (deploy, OOM kill), handlers that had not finished never run, and
      nothing logs it.
    * If the command's process dies during the dispatch (its request was
      killed, for example), the dispatch carries on without it: the
      handlers still run, the timeout still kills those past it, and
      failures are still logged. The command just never learns the
      outcome.
    * If the dispatch cannot run at all, the handlers do not run, and the
      dispatch failure above is the only trace, whether or not the
      command's process is still alive.

  An effect that must happen is therefore not a handler: it reads the
  outbox.
  """

  require Logger

  alias Server.DomainEvents.{Position, Published}

  # Emitted once per handler failure; ServerWeb.Telemetry counts it.
  @failure_event [:server, :domain_events, :handler, :failure]
  # Emitted once per dispatch that could not run; ServerWeb.Telemetry counts it.
  @dispatch_failure_event [:server, :domain_events, :dispatch, :failure]

  @type handler :: (Published.t() -> :ok | {:error, term()})
  @type t :: %__MODULE__{
          supervisor: GenServer.server(),
          handlers: %{module() => [{atom(), handler()}]},
          timeout: pos_integer(),
          max_concurrency: pos_integer(),
          grace: pos_integer()
        }

  @typedoc """
  Every in-process handler, per domain event module, each with its name,
  its classification and its `Server.DomainEvents.Handler` module.
  """
  @type wiring :: %{module() => [{atom(), :best_effort, module()}]}

  @default_timeout 5_000
  # Covers the task start calls and the reports past the last timeout.
  @default_grace 1_000
  # Ecto's own default, for a Repo configured without one.
  @default_pool_size 10

  @enforce_keys [:supervisor, :max_concurrency]
  defstruct [
    :supervisor,
    :max_concurrency,
    handlers: %{},
    timeout: @default_timeout,
    grace: @default_grace
  ]

  @doc """
  Starts the bus's `Task.Supervisor` and makes the bus available to
  `fetch/1`. The composition root starts the application's bus.

  The bus's only process is that supervisor, so it is registered under the
  bus's name, and the bus refers to it by that name, not by its pid: a bus
  fetched before the supervisor restarted still reaches the new one.

  The bus itself goes into `:persistent_term` for `fetch/1`. Nothing erases
  that entry when the supervisor stops, since no process owns it, so it
  outlives the bus; a bus started again under the same name overwrites it.

  Options:

    * `:handlers`: the `t:wiring/0`, required. Raises `ArgumentError` on
      a handler not classified `:best_effort`, or whose module is not
      loaded or does not export `handle/1`.
    * `:name`: the atom `fetch/1` finds the bus by, and its supervisor's
      registered name. Defaults to this module.
    * `:timeout`, `:max_concurrency` and `:grace`: as in `new/2`, which raises
      `ArgumentError` before the supervisor starts.
  """
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    handlers = opts |> Keyword.fetch!(:handlers) |> handler_entries()

    # Built before the supervisor starts, so a refused option leaves nothing
    # running under the name.
    bus =
      for {event_module, handler_name, handler} <- handlers, reduce: new(name, opts) do
        bus -> on(bus, event_module, handler_name, handler)
      end

    with {:ok, supervisor} <- Task.Supervisor.start_link(name: name) do
      # Written once per start, read on every command.
      :persistent_term.put({__MODULE__, name}, bus)
      {:ok, supervisor}
    end
  end

  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    %{
      id: Keyword.get(opts, :name, __MODULE__),
      start: {__MODULE__, :start_link, [opts]},
      type: :supervisor
    }
  end

  @doc """
  The bus started under `name` by `start_link/1`.

  The bus lives in `:persistent_term`, which nothing erases: it outlives
  its supervisor, so a bus fetched after the supervisor stopped for good
  dispatches into a failure that is logged, and a bus started again under
  the same name replaces it.
  """
  @spec fetch(atom()) :: t()
  def fetch(name \\ __MODULE__), do: :persistent_term.get({__MODULE__, name})

  defp handler_entries(wiring) do
    for {event_module, entries} <- wiring, {name, classification, module} <- entries do
      unless classification == :best_effort do
        raise ArgumentError,
              "handler #{name} of #{inspect(event_module)} is classified " <>
                "#{inspect(classification)}, but the bus only runs :best_effort handlers. " <>
                "An effect that must survive a crash is not a bus handler: " <>
                "it is a consumer of the outbox"
      end

      unless Code.ensure_loaded?(module) and function_exported?(module, :handle, 1) do
        raise ArgumentError,
              "handler #{name} of #{inspect(event_module)} is #{inspect(module)}, " <>
                "which is not a loaded module exporting handle/1"
      end

      {event_module, name, &module.handle/1}
    end
  end

  @doc """
  A bus with no handlers, running them under `supervisor`.

  Options:

    * `:timeout`: how long each handler may run before it is killed and
      reported as failed, in milliseconds. Defaults to 5 seconds.
    * `:max_concurrency`: how many handlers of a dispatch run at once; the
      others wait for a slot. Handlers may use the Repo, so it defaults to
      half the Repo's pool size (5 with the default pool of 10), leaving
      connections for the rest of the application.
    * `:grace`: how much longer than that worst case below the command
      waits, in milliseconds, for the task start calls and the reports.
      Defaults to 1 second.

  A handler's timeout starts when it gets its slot, so a dispatch of `n`
  deliveries takes at most `ceil(n / max_concurrency) * timeout`. The
  command waits that long plus the grace, then stops waiting, reports the
  dispatch as failed and returns; the dispatcher carries on and still
  reports its own failures. All three options must be positive integers
  (`:infinity` would leave that wait unbounded): anything else raises
  `ArgumentError`.
  """
  @spec new(GenServer.server(), keyword()) :: t()
  def new(supervisor, opts \\ []) do
    %__MODULE__{
      supervisor: supervisor,
      timeout: positive_integer!(opts, :timeout, fn -> @default_timeout end),
      max_concurrency: positive_integer!(opts, :max_concurrency, &default_max_concurrency/0),
      grace: positive_integer!(opts, :grace, fn -> @default_grace end)
    }
  end

  defp positive_integer!(opts, option, default) do
    case Keyword.get_lazy(opts, option, default) do
      value when is_integer(value) and value > 0 ->
        value

      value ->
        raise ArgumentError,
              "the bus's #{option} must be a positive integer, so that it bounds how long " <>
                "a committed command waits for its dispatch, got: #{inspect(value)}"
    end
  end

  defp default_max_concurrency do
    pool_size = Keyword.get(Server.Repo.config(), :pool_size, @default_pool_size)
    max(div(pool_size, 2), 1)
  end

  @doc "Registers `handler`, named `name`, for the events of `event_module`."
  @spec on(t(), module(), atom(), handler()) :: t()
  def on(%__MODULE__{} = bus, event_module, name, handler)
      when is_atom(event_module) and is_atom(name) and is_function(handler, 1) do
    entry = {name, handler}
    %{bus | handlers: Map.update(bus.handlers, event_module, [entry], &(&1 ++ [entry]))}
  end

  @doc """
  Runs every handler of every published event and waits for them all.
  Always returns `:ok`: the command has committed, so nothing here may fail
  it.

  The handlers run under a dispatcher process of their own, which the
  caller monitors, so even a dispatch that cannot run at all (the bus's
  `Task.Supervisor` is down, for example) only ends in a logged failure
  naming the events whose handlers may not have run.
  """
  @spec dispatch(t(), [Published.t()]) :: :ok
  def dispatch(%__MODULE__{} = bus, published) do
    case deliveries(bus, published) do
      [] -> :ok
      deliveries -> run_contained(bus, deliveries, published)
    end
  end

  defp deliveries(bus, published) do
    for %Published{event: %event_module{}} = event <- published,
        {name, handler} <- Map.get(bus.handlers, event_module, []),
        do: {event, name, handler}
  end

  # The dispatcher is monitored, not linked, so no exit it meets reaches
  # the caller. It carries the caller's callers (the SQL sandbox finds its
  # connection through them) and Logger metadata.
  defp run_contained(bus, deliveries, published) do
    callers = [self() | Process.get(:"$callers", [])]
    metadata = Logger.metadata()

    {dispatcher, ref} =
      spawn_monitor(fn ->
        Process.put(:"$callers", callers)
        Logger.metadata(metadata)
        run_reported(bus, deliveries, published)
      end)

    deadline = deadline(bus, deliveries)

    receive do
      {:DOWN, ^ref, :process, ^dispatcher, :normal} -> :ok
      {:DOWN, ^ref, :process, ^dispatcher, reason} -> report_dispatch_failure(published, reason)
    after
      deadline ->
        Process.demonitor(ref, [:flush])
        report_dispatch_failure(published, {:deadline_passed, deadline})
    end
  end

  # Each batch of up to max_concurrency deliveries takes at most one
  # timeout, since a handler's timer starts when it gets its slot.
  defp deadline(bus, deliveries) do
    batches = div(length(deliveries) + bus.max_concurrency - 1, bus.max_concurrency)
    batches * bus.timeout + bus.grace
  end

  # The caller may be gone by the time the dispatch fails, so the
  # dispatcher reports its own failure and then ends normally, which keeps
  # the caller from reporting it twice. The task stream links the
  # dispatcher to a helper process that makes the task start calls;
  # trapping exits turns that helper's death (the supervisor stopped while
  # it waited) into an exit raised here instead of a signal that kills the
  # dispatcher unreported.
  defp run_reported(bus, deliveries, published) do
    Process.flag(:trap_exit, true)
    run_deliveries(bus, deliveries)
  catch
    kind, reason ->
      report_dispatch_failure(published, Exception.format(kind, reason, __STACKTRACE__))
  end

  # Up to max_concurrency deliveries run at once, each with the bus's
  # timeout from its own start; a delivery still running then is killed and
  # reported.
  defp run_deliveries(bus, deliveries) do
    bus.supervisor
    |> Task.Supervisor.async_stream_nolink(deliveries, &run_isolated/1,
      max_concurrency: bus.max_concurrency,
      timeout: bus.timeout,
      on_timeout: :kill_task
    )
    # Results come back in delivery order, so zipping pairs each with its
    # delivery. Every result is inspected: a failure must never go unseen.
    |> Enum.zip(deliveries)
    |> Enum.each(fn
      {{:ok, :ok}, _delivery} -> :ok
      {{:ok, {:error, reason}}, delivery} -> report_failure(delivery, reason)
      {{:exit, reason}, delivery} -> report_failure(delivery, {:exit, reason})
    end)
  end

  # Turns a raise, throw or exit inside the handler into a failure result,
  # so the task ends normally and its result says what happened.
  defp run_isolated({event, _name, handler}) do
    case handler.(event) do
      :ok -> :ok
      {:error, reason} -> {:error, reason}
      other -> {:error, {:unexpected_return, other}}
    end
  catch
    kind, reason -> {:error, Exception.format(kind, reason, __STACKTRACE__)}
  end

  # The message names everything needed to find the failure; the telemetry
  # event carries the same facts as structured metadata.
  defp report_failure({%Published{} = event, name, _handler}, reason) do
    Logger.error(
      "domain event handler #{name} failed for #{event.type} #{event.event_id} " <>
        "at position #{Position.to_string(Position.of(event))}: #{describe(reason)}"
    )

    :telemetry.execute(@failure_event, %{count: 1}, %{
      type: event.type,
      event_id: event.event_id,
      transaction_id: event.transaction_id,
      sequence: event.sequence,
      handler: name,
      reason: reason
    })
  end

  defp report_dispatch_failure(published, reason) do
    events =
      Enum.map_join(published, ", ", &describe_event/1)

    Logger.error(
      "domain event dispatch failed for #{events}, so their handlers may not have run: " <>
        describe(reason)
    )

    :telemetry.execute(@dispatch_failure_event, %{count: 1}, %{
      events: Enum.map(published, &Map.take(&1, [:type, :event_id, :transaction_id, :sequence])),
      reason: reason
    })
  end

  defp describe_event(%Published{} = event),
    do: "#{event.type} #{event.event_id} at position #{Position.to_string(Position.of(event))}"

  defp describe(reason) when is_binary(reason), do: reason
  defp describe({:unexpected_return, value}), do: "returned #{inspect(value)} instead of :ok"

  defp describe({:deadline_passed, deadline}),
    do: "it did not end within #{deadline} ms; it carries on and reports its own failures"

  defp describe(reason), do: inspect(reason)
end
