defmodule Bot.Discord.Infrastructure.DomainEventDispatcher do
  @moduledoc """
  Hands one domain event to every `Bot.Discord.Infrastructure.DomainEventHandler`
  configured, for `Bot.Discord.Infrastructure.DomainEventStream`.

  Each handler is its own failure domain. It runs in a task of its own,
  under the task supervisor given as `:task_supervisor`, unlinked from the
  stream, all of a domain event's handlers at once, and the dispatch returns
  once each has finished or was stopped. A handler fails when it raises,
  throws or exits, when a process linked to its task takes it down, when it
  returns anything but `:ok` (such as `{:error, reason}`), or when it runs
  past `:timeout`, after which its task is killed. Every handler runs
  whatever the others do, and a failure never reaches the stream.

  Each failure is logged as an error that names the handler, the domain
  event's type, its envelope ID and the stream position it was delivered at
  (the SSE message's ID), such as `The domain event handler Bot.StatusCards
  failed on RosterChanged 0193... (position 7421-3): it did not finish
  within 15000 ms`, and emits the `:telemetry` event
  `failure_telemetry_event/0`. A crash is logged without the arguments of
  its stack frames, and what a handler returned, or the reason a linked
  process exited with, only by its shape, such as `{:error, a binary}` (see
  `Bot.Discord.Infrastructure.Crash`), so no domain event's payload or
  Discord response body reaches the log.

  A failed handler is not retried here. The dispatch returns `:ok` when
  every critical handler (see `Bot.Discord.Infrastructure.DomainEventHandler`)
  succeeded, whatever the others did: the domain event counts as handled,
  and the stream moves past it, since those handlers render current state,
  as status cards do, so the next domain event about the same thing repairs
  an edit a failure missed. It returns `{:critical_failure, error}` when a
  critical handler failed, `error` naming each failed critical handler and
  why, one per line, as the log lines do (no payload): the stream then
  holds back the Event's later domain events behind this one.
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
  `event_id` and `position`.
  """
  @spec failure_telemetry_event() :: [:bot | :domain_events | :handler | :failure, ...]
  def failure_telemetry_event, do: @failure_telemetry_event

  @typedoc """
  How the dispatch went: `:ok`, or `{:critical_failure, error}` when a
  critical handler failed, `error` naming each one and why.
  """
  @type result :: :ok | {:critical_failure, String.t()}

  @doc """
  Runs every handler on `event`, which the stream delivered at `position`
  (the SSE message's ID, an opaque token, `nil` for a message that carried
  none), and returns once all of them finished or were stopped, saying
  whether a critical handler failed (`t:result/0`).
  """
  @spec dispatch(DomainEvent.t(), String.t() | nil, [option()]) :: result()
  def dispatch(event, position, options) do
    handlers = Keyword.fetch!(options, :handlers)
    timeout = Keyword.fetch!(options, :timeout)
    # Every task starts at once, after this, so none is stopped for its
    # timeout before this deadline.
    deadline = System.monotonic_time(:millisecond) + timeout

    options
    |> Keyword.fetch!(:task_supervisor)
    |> Task.Supervisor.async_stream_nolink(handlers, &{&1, run(&1, event)},
      timeout: timeout,
      on_timeout: :kill_task,
      max_concurrency: max(length(handlers), 1),
      ordered: false,
      zip_input_on_exit: true
    )
    |> Enum.map(&report(&1, event, position, timeout, deadline))
    |> critical_failures()
  end

  # Each failed handler, critical or not, is logged already; only the
  # critical ones hold back the Event.
  defp critical_failures(reports) do
    case for({:failed, handler, line} <- reports, critical?(handler), do: line) do
      [] -> :ok
      lines -> {:critical_failure, Enum.join(lines, "\n")}
    end
  end

  @doc """
  Whether a failure of `handler` holds back its Event: true only when it
  defines the optional `critical?/0` and that answers true. A handler
  that leaves the callback out is not critical, nor is one whose
  `critical?/0` answers false. The dispatch asks it of a failed handler
  only, in the stream's process.
  """
  @spec critical?(module()) :: boolean()
  def critical?(handler) do
    Code.ensure_loaded?(handler) and function_exported?(handler, :critical?, 0) and
      handler.critical?() == true
  end

  # Inside the handler's task: a raise, throw or exit becomes a result, so
  # it is logged once, here, rather than as a task crash report too. It is
  # formatted without the arguments of its stack frames, which can hold the
  # domain event: payloads stay out of the log, as they do on the server.
  defp run(handler, event) do
    {:returned, handler.handle_event(event)}
  catch
    kind, reason -> {:crashed, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end

  defp report({:ok, {_handler, {:returned, :ok}}}, _event, _position, _timeout, _deadline),
    do: :ok

  defp report({:ok, {handler, {:returned, returned}}}, event, position, _timeout, _deadline),
    do: log_failure(handler, event, position, "it returned #{Crash.shape(returned)}")

  defp report({:ok, {handler, {:crashed, crash}}}, event, position, _timeout, _deadline),
    do: log_failure(handler, event, position, crash)

  # The task stopped for its timeout, or taken down by a linked process that
  # exited with :timeout, as a GenServer.call/3 that timed out does: only
  # the time tells them apart, since the task cannot have timed out before
  # the deadline.
  defp report({:exit, {handler, :timeout}}, event, position, timeout, deadline) do
    if System.monotonic_time(:millisecond) >= deadline,
      do: log_failure(handler, event, position, "it did not finish within #{timeout} ms"),
      else: log_failure(handler, event, position, "it exited: :timeout")
  end

  # An exit signal from a process linked to the task, which no catch sees.
  defp report({:exit, {handler, reason}}, event, position, _timeout, _deadline),
    do: log_failure(handler, event, position, "it exited: #{Crash.shape(reason)}")

  defp log_failure(handler, event, position, why) do
    line =
      "The domain event handler #{inspect(handler)} failed on #{event.type} #{event.id} " <>
        "(position #{position}): #{why}"

    Logger.error(line)

    :telemetry.execute(@failure_telemetry_event, %{count: 1}, %{
      handler: handler,
      event_type: event.type,
      event_id: event.id,
      position: position
    })

    {:failed, handler, line}
  end
end
