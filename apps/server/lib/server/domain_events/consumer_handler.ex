defmodule Server.DomainEvents.ConsumerHandler do
  @moduledoc """
  The handler of a durable consumer of the outbox that runs in the server
  (`Server.DomainEvents.Consumer`): it gets every domain event of the
  outbox past the consumer's checkpoint, in reading order, as the outbox
  stores it (`Server.DomainEvents.StoredEvent`), and deals with it, or
  leaves it alone.

  It returns `:ok` once it dealt with the domain event, its checkpoint
  then saved past it. A failure it cannot deal with is raised: the
  consumer tells the database away for a moment from a crash, and reports
  a crash, so a domain event it crashes on 3 times in a row is parked for
  a Janus admin to replay or dismiss. Delivery is at least once (a crash
  between its effect and the checkpoint's save, a replay, a cleared
  checkpoint), so it must be idempotent.
  """

  alias Server.DomainEvents.StoredEvent

  @doc "Deals with one stored domain event, or leaves it alone."
  @callback handle(StoredEvent.t()) :: :ok
end
