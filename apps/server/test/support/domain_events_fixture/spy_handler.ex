defmodule Server.DomainEventsFixture.SpyHandler do
  @moduledoc """
  A handler module that sends `{:handled, published}` to the process that
  dispatched the event (the first of the task's `$callers`), so a test sees
  each event it handled.
  """

  @behaviour Server.DomainEvents.Handler

  @impl true
  def handle(published) do
    [dispatcher | _callers] = Process.get(:"$callers")
    send(dispatcher, {:handled, published})
    :ok
  end
end
