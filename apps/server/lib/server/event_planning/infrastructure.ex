defmodule Server.EventPlanning.Infrastructure do
  @moduledoc """
  The Event Planning context's infrastructure layer: the repositories over
  Postgres, the generation of new IDs, the mapping of its domain events
  to the outbox, and the scheduler's jobs: the one that marks the events
  that ended as took place (`TookPlaceScheduler`), the one that archives
  the events that took place once their archiving delay has passed
  (`ArchivingScheduler`), the one that closes the date polls whose
  deadline has passed (`PollDeadlineScheduler`), and the one that bumps the
  open date polls a bump is due for (`PollBumpScheduler`). It may use the domain and
  application layers and the context's deps; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :infrastructure,
    exports: [EctoDatePollRepository, EctoEventRepository, EctoParticipationRepository]
end
