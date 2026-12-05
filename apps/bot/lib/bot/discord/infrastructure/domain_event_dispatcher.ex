defmodule Bot.Discord.Infrastructure.DomainEventDispatcher do
  @moduledoc """
  Hands one domain event to every `Bot.Discord.Infrastructure.DomainEventHandler`
  configured, for `Bot.Discord.Infrastructure.DomainEventStream`.

  Each handler is its own failure domain. It runs in a task of its own,
  under the task supervisor given as `:task_supervisor`, unlinked from the
  stream, all of an event's handlers at once, and the dispatch returns once
  each has finished or was stopped. A handler fails when it raises, throws
  or exits, when a process linked to its task takes it down, when it
  returns anything but `:ok` (such as `{:error, reason}`), or when it runs
  past `:timeout`, after which its task is killed. Every handler runs
  whatever the others do, and a failure never reaches the stream.

  Each failure is logged as an error that names the handler, the event's
  type, its envelope ID and the sequence the stream delivered it at, such
  as `The domain event handler Bot.StatusCards failed on RosterChanged
  0193... (sequence 42): it did not finish within 5000 ms`, and emits the
  `:telemetry` event `failure_telemetry_event/0`. A crash is logged without
  the arguments of its stack frames, and what a handler returned, or the
  reason a linked process exited with, only by its shape, such as
  `{:error, a binary}` (see `Bot.Discord.Infrastructure.Crash`), so no
  event payload or Discord response body reaches the log.

  A failed handler is not retried, and the event still counts as handled:
  the stream moves past it. The handlers render current state, as status
  cards do, so the next event about the same thing repairs an edit a
  failure missed, while a retry would hold up every event behind it.
  """

  require Logger

  alias Bot.Discord.Infrastructure.Crash
  alias Janus.Client.DomainEvent

  @typedoc """
  - `:handlers`: the handler modules, each a `DomainEventHandler`.
  - `:task_supervisor`: the `Task.Supervisor` the handlers run under.
  - `:timeout`: how long each handler may run, in milliseconds.
  """
  @type option ::
          {:handlers, [module()]}
          | {:task_supervisor, Supervisor.supervisor()}
          | {:timeout, pos_integer()}

  @failure_telemetry_event [:bot, :domain_events, :handler, :failure]

  @doc """
  The `:telemetry` event emitted once per handler failure, with the
  measurement `count` (1) and the metadata `handler`, `event_type`,
  `event_id` and `sequence`.
  """
  @spec failure_telemetry_event() :: [:bot | :domain_events | :handler | :failure, ...]
  def failure_telemetry_event, do: @failure_telemetry_event

  @doc """
  Runs every handler on `event`, which the stream delivered at `sequence`
  (the SSE message's ID, `nil` for a message that carried none), and
  returns once all of them finished or were stopped.
  """
  @spec dispatch(DomainEvent.t(), String.t() | nil, [option()]) :: :ok
  def dispatch(event, sequence, options) do
    handlers = Keyword.fetch!(options, :handlers)
    timeout = Keyword.fetch!(options, :timeout)

    options
    |> Keyword.fetch!(:task_supervisor)
    |> Task.Supervisor.async_stream_nolink(handlers, &run(&1, event),
      timeout: timeout,
      on_timeout: :kill_task,
      max_concurrency: max(length(handlers), 1)
    )
    |> Enum.zip(handlers)
    |> Enum.each(fn {result, handler} -> report(result, handler, event, sequence, timeout) end)
  end

  # Inside the handler's task: a raise, throw or exit becomes a result, so
  # it is logged once, here, rather than as a task crash report too. It is
  # formatted without the arguments of its stack frames, which can hold the
  # event: payloads stay out of the log, as they do on the server.
  defp run(handler, event) do
    {:returned, handler.handle_event(event)}
  catch
    kind, reason -> {:crashed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end

  defp report({:ok, {:returned, :ok}}, _handler, _event, _sequence, _timeout), do: :ok

  defp report({:ok, {:returned, returned}}, handler, event, sequence, _timeout),
    do: log_failure(handler, event, sequence, "it returned #{Crash.shape(returned)}")

  defp report({:ok, {:crashed, crash}}, handler, event, sequence, _timeout),
    do: log_failure(handler, event, sequence, crash)

  defp report({:exit, :timeout}, handler, event, sequence, timeout),
    do: log_failure(handler, event, sequence, "it did not finish within #{timeout} ms")

  # An exit signal from a process linked to the task, which no catch sees.
  defp report({:exit, reason}, handler, event, sequence, _timeout),
    do: log_failure(handler, event, sequence, "it exited: #{Crash.shape(reason)}")

  defp log_failure(handler, event, sequence, why) do
    Logger.error(
      "The domain event handler #{inspect(handler)} failed on #{event.type} #{event.id} " <>
        "(sequence #{sequence}): #{why}"
    )

    :telemetry.execute(@failure_telemetry_event, %{count: 1}, %{
      handler: handler,
      event_type: event.type,
      event_id: event.id,
      sequence: sequence
    })
  end
end
