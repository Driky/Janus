defmodule Bot.Discord.Infrastructure.DomainEventDispatcherTest do
  use ExUnit.Case, async: true

  import Bot.Test.DomainEvents
  import Mox

  alias Bot.Discord.Infrastructure.DomainEventDispatcher

  setup :verify_on_exit!

  setup do
    {:ok, task_supervisor: start_supervised!(Task.Supervisor)}
  end

  test "hands the event to every configured handler", %{task_supervisor: task_supervisor} do
    event = roster_changed("0193f1a2-0000-7000-8000-000000000001")
    sequence = 7
    handlers = [Bot.DomainEventHandlerMock, Bot.OtherDomainEventHandlerMock]
    expect(Bot.DomainEventHandlerMock, :handle_event, fn ^event -> :ok end)
    expect(Bot.OtherDomainEventHandlerMock, :handle_event, fn ^event -> :ok end)

    :ok =
      DomainEventDispatcher.dispatch(event, sequence,
        handlers: handlers,
        task_supervisor: task_supervisor,
        timeout: 1_000
      )
  end
end
