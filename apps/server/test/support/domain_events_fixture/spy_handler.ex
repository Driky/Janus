defmodule Server.DomainEventsFixture.SpyHandler do
  @moduledoc """
  A handler module that sends `{:handled, published}` to the process that
  called `report_to/1` for the domain event's notebook, so a test sees each
  domain event it handled, wherever the bus runs the handler.
  """

  @behaviour Server.DomainEvents.Handler

  @doc """
  Makes the calling process the one the spy reports the domain events of
  `notebook` to. The name is dropped when the process exits.
  """
  @spec report_to(String.t()) :: :ok
  def report_to(notebook) do
    :yes = :global.register_name(name(notebook), self())
    :ok
  end

  @impl true
  def handle(published) do
    _pid = :global.send(name(published.event.notebook), {:handled, published})
    :ok
  end

  defp name(notebook), do: {__MODULE__, notebook}
end
