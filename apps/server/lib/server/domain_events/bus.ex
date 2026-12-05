defmodule Server.DomainEvents.Bus do
  @moduledoc """
  Dispatches published events to the in-process handlers registered for
  their domain event's module, once the command has committed.

  Every handler runs in a task of its own under a `Task.Supervisor`, so it
  is its own failure domain: a raise, throw or exit inside it, an
  `{:error, reason}` return, or running past the timeout counts as a
  failure, and the other handlers run all the same. A handler failure never
  fails the command, which has already committed. Each failure is logged
  with the handler's name, the event's type, ID and sequence, and emits the
  `[:server, :domain_events, :handler, :failure]` telemetry event with the
  same metadata.
  """

  require Logger

  alias Server.DomainEvents.Published

  # Emitted once per handler failure; ServerWeb.Telemetry counts it.
  @failure_event [:server, :domain_events, :handler, :failure]

  @type handler :: (Published.t() -> :ok | {:error, term()})
  @type t :: %__MODULE__{
          supervisor: GenServer.server(),
          handlers: %{module() => [{atom(), handler()}]},
          timeout: timeout()
        }

  @enforce_keys [:supervisor]
  defstruct [:supervisor, handlers: %{}, timeout: 5_000]

  @doc """
  A bus with no handlers, running them under `supervisor`.

  Options:

    * `:timeout`: how long each handler may run before it is killed, in
      milliseconds. Defaults to 5 seconds.
  """
  @spec new(GenServer.server(), keyword()) :: t()
  def new(supervisor, opts \\ []) do
    %__MODULE__{supervisor: supervisor, timeout: Keyword.get(opts, :timeout, 5_000)}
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
  Always returns `:ok`.
  """
  @spec dispatch(t(), [Published.t()]) :: :ok
  def dispatch(%__MODULE__{} = bus, published) do
    deliveries =
      for %Published{event: %event_module{}} = event <- published,
          {name, handler} <- Map.get(bus.handlers, event_module, []),
          do: {event, name, handler}

    bus.supervisor
    |> Task.Supervisor.async_stream_nolink(deliveries, &run_isolated/1,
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
      {:error, reason} -> {:error, reason}
      _ok -> :ok
    end
  catch
    kind, reason -> {:error, Exception.format(kind, reason, __STACKTRACE__)}
  end

  defp report_failure({%Published{} = event, name, _handler}, reason) do
    Logger.error(
      "domain event handler #{name} failed for #{event.type} #{event.event_id} " <>
        "at sequence #{event.sequence}: #{describe(reason)}",
      event_type: event.type,
      event_id: event.event_id,
      sequence: event.sequence,
      handler: name
    )

    :telemetry.execute(@failure_event, %{count: 1}, %{
      type: event.type,
      event_id: event.event_id,
      sequence: event.sequence,
      handler: name,
      reason: reason
    })
  end

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(reason), do: inspect(reason)
end
