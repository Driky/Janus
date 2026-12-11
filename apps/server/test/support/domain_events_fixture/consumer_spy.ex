defmodule Server.DomainEventsFixture.ConsumerSpy do
  @moduledoc """
  A handler of a durable consumer of the outbox
  (`Server.DomainEvents.ConsumerHandler`) that sends `{:handled, stored}`
  to the process that called `report_to/1` for the stored domain event's
  notebook, so a test sees each one it handled, wherever the consumer
  runs. It leaves alone the rows of every other notebook, such as those
  other tests committed.

  A note's body scripts what handling it does: `"crash"` raises, as a bug
  would; `"crash with the payload"` raises a `MatchError` that holds the
  stored domain event's payload, as a match on a value it carried would; `"database away"` raises the error of a pool that could not hand
  out a connection; `"database away once"` raises it the first time the
  process handling it handles it, and handles it the next.
  """

  @behaviour Server.DomainEvents.ConsumerHandler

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
  def handle(%{payload: %{"notebook" => notebook, "body" => body}} = stored) do
    case :global.whereis_name(name(notebook)) do
      :undefined -> :ok
      pid -> act(pid, body, stored)
    end
  end

  def handle(_stored), do: :ok

  defp act(_pid, "crash", _stored), do: raise("the consumer spy crashed, as asked")

  defp act(_pid, "crash with the payload", stored), do: raise(MatchError, term: stored.payload)

  defp act(_pid, "database away", _stored),
    do: raise(DBConnection.ConnectionError, "the connection to Postgres was lost")

  defp act(pid, "database away once", stored) do
    if Process.put({__MODULE__, :away_once, stored.event_id}, true),
      do: act(pid, :handled, stored),
      else: act(pid, "database away", stored)
  end

  defp act(pid, _body, stored) do
    send(pid, {:handled, stored})
    :ok
  end

  defp name(notebook), do: {__MODULE__, notebook}
end
