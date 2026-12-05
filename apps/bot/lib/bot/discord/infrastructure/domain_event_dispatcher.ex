defmodule Bot.Discord.Infrastructure.DomainEventDispatcher do
  @moduledoc """
  Hands one domain event to every `Bot.Discord.Infrastructure.DomainEventHandler`.
  """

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
  @spec dispatch(DomainEvent.t(), String.t() | integer(), [option()]) :: :ok
  def dispatch(event, _sequence, options) do
    options
    |> Keyword.fetch!(:task_supervisor)
    |> Task.Supervisor.async_stream_nolink(
      Keyword.fetch!(options, :handlers),
      & &1.handle_event(event),
      timeout: Keyword.fetch!(options, :timeout)
    )
    |> Stream.run()
  end
end
