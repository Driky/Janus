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

  @doc "Runs every handler on `event`, which the stream delivered at `sequence`."
  @spec dispatch(DomainEvent.t(), String.t(), [option()]) :: :ok
  def dispatch(event, sequence, options) do
    handlers = Keyword.fetch!(options, :handlers)

    options
    |> Keyword.fetch!(:task_supervisor)
    |> Task.Supervisor.async_stream_nolink(handlers, &run(&1, event),
      timeout: Keyword.fetch!(options, :timeout)
    )
    |> Enum.zip(handlers)
    |> Enum.each(fn {result, handler} -> report(result, handler, event, sequence) end)
  end

  defp run(handler, event) do
    handler.handle_event(event)
  catch
    kind, reason -> {:crashed, Exception.format(kind, reason, __STACKTRACE__)}
  end

  defp report({:ok, :ok}, _handler, _event, _sequence), do: :ok

  defp report({:ok, {:crashed, crash}}, handler, event, sequence),
    do: log_failure(handler, event, sequence, crash)

  defp report({:ok, returned}, handler, event, sequence),
    do: log_failure(handler, event, sequence, "it returned #{inspect(returned)}")

  defp log_failure(handler, event, sequence, why) do
    Logger.error(
      "The domain event handler #{inspect(handler)} failed on #{event.type} #{event.id} " <>
        "(sequence #{sequence}): #{why}"
    )
  end
end
