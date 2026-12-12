defmodule Server.EventPlanning.Infrastructure.ArchivingScheduler do
  @moduledoc """
  The scheduler's job that archives the events that took place whose
  archiving delay has passed, through
  `Server.EventPlanning.Application.ArchiveDueEvents`.
  """

  require Logger

  alias Server.EventPlanning.Application.ArchiveDueEvents
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.SchedulerRuns

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @archived_event [:server, :event_planning, :archiving, :archived]

  # How its failures are logged (see SchedulerRuns).
  @wording %{
    run: "archiving events that took place",
    event: &__MODULE__.archiving_event/1
  }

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
    now = Keyword.fetch!(options, :now)

    outcome =
      ArchiveDueEvents.run(
        events,
        now,
        Keyword.fetch!(options, :archive_after),
        Keyword.fetch!(options, :batch_size),
        &SchedulerRuns.database_away?/2
      )

    if outcome.archived > 0, do: report_archived(outcome.archived, now)
    :ok = SchedulerRuns.report_failures(outcome, @wording)
    :telemetry.execute(@archived_event, %{count: outcome.archived}, %{})
    outcome
  end

  @doc false
  @spec archiving_event(String.t()) :: String.t()
  def archiving_event(event_id), do: "archiving event #{event_id}"

  defp report_archived(archived, now) do
    Logger.info(
      "archived #{archived} events that took place, their archiving delay having passed at " <>
        DateTime.to_iso8601(now)
    )
  end
end
