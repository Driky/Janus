defmodule Bot.Discord.Infrastructure.DomainEventHandlerSupervisor do
  @moduledoc """
  The task supervisor the domain event handlers run under, one task per
  handler and domain event (see
  `Bot.Discord.Infrastructure.DomainEventDispatcher`), unlinked from
  `Bot.Discord.Infrastructure.DomainEventStream`, so a handler that dies
  never takes the stream down with it.
  `Bot.Discord.Infrastructure.DomainEventStreamSupervisor` starts it before
  the stream, under this module's name.
  """

  @doc false
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg) do
    Supervisor.child_spec({Task.Supervisor, name: __MODULE__}, id: __MODULE__)
  end
end
