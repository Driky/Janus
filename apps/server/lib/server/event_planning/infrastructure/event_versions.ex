defmodule Server.EventPlanning.Infrastructure.EventVersions do
  @moduledoc """
  The numbering rule of the Event version, in one place.

  An Event's version, `version` on its row in `event_planning.events`,
  counts the domain events recorded about it. A command that records `n`
  domain events about an Event advances its version by `n`, in its
  transaction and under the row's lock, and its domain events take the
  consecutive versions in recorded order, the last one the Event's new
  version; a command that records none leaves it as it is. The repositories
  advance it in the statement that changes the Event, or, for a change of a
  participation, in the statement that checks the Event's status, and hand
  `pair/2` the version the statement returned, so each domain event reaches
  the outbox with its own (`Server.DomainEvents.VersionedDomainEvent`).
  """

  alias Server.DomainEvents.VersionedDomainEvent

  @doc "By how much a command that records `domain_events` advances its Event's version."
  @spec advance_by([struct()]) :: non_neg_integer()
  def advance_by(domain_events), do: length(domain_events)

  @doc """
  Pairs `domain_events`, all about one Event, with the Event versions they
  produced, once the command advanced the Event's version to
  `event_version`: consecutive, in recorded order, the last one
  `event_version`.
  """
  @spec pair([struct()], non_neg_integer()) :: [VersionedDomainEvent.t()]
  def pair(domain_events, event_version) do
    first = event_version - advance_by(domain_events) + 1

    domain_events
    |> Enum.with_index(first)
    |> Enum.map(fn {domain_event, version} -> VersionedDomainEvent.new(domain_event, version) end)
  end
end
