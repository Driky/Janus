defmodule Server.EventPlanning.Infrastructure do
  @moduledoc """
  The Event Planning context's infrastructure layer: the repository over
  Postgres, the generation of new IDs, the mapping of its domain events
  to the outbox, the scheduler's job that marks the events that ended
  as took place (`TookPlaceScheduler`), and the policy that archives an
  event once it took place (`ArchiveWhenTookPlace`), a durable consumer of
  the outbox. It may use the domain and application layers and the
  context's deps; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :infrastructure,
    exports: [EctoEventRepository, EctoParticipationRepository]
end
