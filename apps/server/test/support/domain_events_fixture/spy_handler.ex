defmodule Server.DomainEventsFixture.SpyHandler do
  @moduledoc """
  A handler module that sends `{:handled, published}` to the process that
  ran the command (the last of the task's `$callers`, behind the bus's
  dispatcher), so a test sees each event it handled.
  """

  @behaviour Server.DomainEvents.Handler

  @impl true
  def handle(published) do
    command_process = :"$callers" |> Process.get() |> List.last()
    send(command_process, {:handled, published})
    :ok
  end
end
