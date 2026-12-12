defmodule Server.EventPlanning.Infrastructure.ArchivingScheduler do
  @moduledoc """
  The scheduler's job that archives the events that took place whose
  archiving delay has passed, through
  `Server.EventPlanning.Application.ArchiveDueEvents`.
  """

  alias Server.EventPlanning.Application.ArchiveDueEvents
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @archived_event [:server, :event_planning, :archiving, :archived]

  @doc """
  Archives the events that took place whose archiving delay has passed,
  once.

  Options: `:batch_size`, `:archive_after`, the archiving delay, in
  milliseconds, `:now`, the current instant, in UTC, and `:events`, the
  implementation of `Server.EventPlanning.Domain.EventRepository` it
  reads and archives through, `EctoEventRepository` unless given.
  """
  @spec archive(keyword()) :: ArchiveDueEvents.outcome()
  def archive(options) do
    events = Keyword.get(options, :events, EctoEventRepository)

    outcome =
      ArchiveDueEvents.run(
        events,
        Keyword.fetch!(options, :now),
        Keyword.fetch!(options, :archive_after),
        Keyword.fetch!(options, :batch_size)
      )

    :telemetry.execute(@archived_event, %{count: outcome.archived}, %{})
    outcome
  end
end
