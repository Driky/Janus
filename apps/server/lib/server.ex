defmodule Server do
  @moduledoc """
  The core of the modular monolith: one bounded context per sub-boundary,
  plus the platform modules they share (`Server.Repo`,
  `Server.DomainEvents`, `Server.Health`, `Server.Release`).

  `Server` is a boundary (see the `boundary` library). Each bounded context
  is a sub-boundary, `Server.<Context>`, split into `Domain`, `Application`
  and `Infrastructure` sub-boundaries declared with `Server.Layer`. The
  exports below are everything the web layer (`ServerWeb`) may call: add
  `{<Context>, :all}` for each context, which exports the context's root
  module and whatever that context chooses to export, never its internals.
  See the "Boundaries" section of `apps/server/README.md`.
  """

  use Boundary,
    deps: [],
    exports: [
      Health,
      {DiscordIntegration, :all},
      {EventPlanning, :all},
      {Identity, :all},
      DomainEvents.ClaimedReplay,
      DomainEvents.ConsumerPositions,
      DomainEvents.Feed,
      DomainEvents.FrozenEventRow,
      DomainEvents.FrozenEvents,
      DomainEvents.OneTimeEffects,
      DomainEvents.ParkedStreamMessageRow,
      DomainEvents.ParkedStreamMessages,
      DomainEvents.Position,
      DomainEvents.StoredEvent,
      DomainEvents.StreamCrashes
    ]
end
