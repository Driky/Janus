defmodule Bot.Discord.Infrastructure.DomainEventDispatcher do
  @moduledoc """
  Hands one domain event to every `Bot.Discord.Infrastructure.DomainEventHandler`.
  """

  require Logger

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
  @spec failure_telemetry_event() :: [atom()]
  def failure_telemetry_event, do: @failure_telemetry_event

  @doc "Runs every handler on `event`, which the stream delivered at `sequence`."
  @spec dispatch(DomainEvent.t(), String.t(), [option()]) :: :ok
  def dispatch(event, sequence, options) do
    handlers = Keyword.fetch!(options, :handlers)
    timeout = Keyword.fetch!(options, :timeout)

    options
    |> Keyword.fetch!(:task_supervisor)
    |> Task.Supervisor.async_stream_nolink(handlers, &run(&1, event),
      timeout: timeout,
      on_timeout: :kill_task
    )
    |> Enum.zip(handlers)
    |> Enum.each(fn {result, handler} -> report(result, handler, event, sequence, timeout) end)
  end

  defp run(handler, event) do
    handler.handle_event(event)
  catch
    kind, reason -> {:crashed, Exception.format(kind, reason, __STACKTRACE__)}
  end

  defp report({:ok, :ok}, _handler, _event, _sequence, _timeout), do: :ok

  defp report({:ok, {:crashed, crash}}, handler, event, sequence, _timeout),
    do: log_failure(handler, event, sequence, crash)

  defp report({:ok, returned}, handler, event, sequence, _timeout),
    do: log_failure(handler, event, sequence, "it returned #{inspect(returned)}")

  defp report({:exit, :timeout}, handler, event, sequence, timeout),
    do: log_failure(handler, event, sequence, "it did not finish within #{timeout} ms")

  defp report({:exit, reason}, handler, event, sequence, _timeout),
    do: log_failure(handler, event, sequence, "it exited: #{inspect(reason)}")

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
