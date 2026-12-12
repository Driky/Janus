defmodule Server.EventPlanning.Infrastructure.SchedulerRuns do
  @moduledoc """
  What the scheduler's jobs of Event Planning share once a run of their
  use case returns: which failure is the database away, and how the
  failures of a run are logged. Each job gives its own wording, so a log
  line says which job it comes from: the marking of the events that ended
  as took place (`TookPlaceScheduler`) and the archiving of the events
  whose archiving delay has passed (`ArchivingScheduler`).

  An event the run could not change for a reason of its own is logged as
  an error, naming it; it stays as it is, and the next run reads it
  again. That covers an event whose change failed, one stored as the
  domain no longer takes it, which the read answers with its ID and goes
  past, and one the domain refused, logged with the refusal's reason. The
  database away (`database_away?/2`) stops the run at the event that met
  it, with one warning naming the event. A read that fails, whether it
  raises, throws or exits, stops the run too: a warning when the database
  is away, an error with the failure otherwise, such as a missing table
  or grant.
  """

  require Logger

  alias Server.DomainEvents.Feed

  @typedoc """
  How a job names its work in its log lines: `run`, the whole run (such as
  "marking events as took place"), and `event`, the work on the event
  with the given ID (such as "marking event <ID> as took place").
  """
  @type wording :: %{run: String.t(), event: (String.t() -> String.t())}

  @typedoc "The failures of a run, as its use case reports them."
  @type failures :: %{
          required(:failed) => [map()],
          required(:stopped_by) => map() | nil,
          optional(atom()) => term()
        }

  @doc """
  Whether a failure is the database away for a moment (Postgres
  restarting, the pool out of connections), which is routine and stops
  the run: every event after the one that met it would meet it too. Any
  other failure (a missing table or grant, a bug) would fail the same way
  again, so it is logged as an error, where it stays visible. Either way
  the next run tries again. DBConnection exits from a checkout, rather
  than raising, when the pool it checks out from is gone or goes down
  meanwhile, as when the repository's pool restarts.
  """
  @spec database_away?(:error | :exit | :throw, term()) :: boolean()
  def database_away?(:error, reason), do: is_exception(reason) and Feed.retryable?(reason)
  def database_away?(:exit, {_reason, {DBConnection.Holder, :checkout, _args}}), do: true
  def database_away?(_kind, _reason), do: false

  @doc "Logs the events a run could not change, then what stopped it, if anything did."
  @spec report_failures(failures(), wording()) :: :ok
  def report_failures(outcome, wording) do
    Enum.each(outcome.failed, &report_failed(&1, wording))
    if outcome.stopped_by, do: report_stopped(outcome.stopped_by, wording)
    :ok
  end

  defp cause(:error, exception), do: Exception.message(exception)
  defp cause(:exit, reason), do: Exception.format_exit(reason)

  defp report_stopped(%{event_id: nil, kind: kind, reason: reason} = failure, wording) do
    if database_away?(kind, reason) do
      Logger.warning(
        "#{wording.run} could not run, the database is away; the next run tries again: " <>
          cause(kind, reason)
      )
    else
      Logger.error(
        "#{wording.run} failed; the next run tries again: " <>
          Exception.format(kind, reason, failure.stacktrace)
      )
    end
  end

  # Only the database away stops a run at an event.
  defp report_stopped(%{event_id: event_id, kind: kind, reason: reason}, wording) do
    Logger.warning(
      "#{wording.event.(event_id)} could not run, the database is away; the run stops " <>
        "there, and the next one tries again: " <> cause(kind, reason)
    )
  end

  # An event that failed otherwise stays as it is, and the next run reads
  # it again. One the domain refused raised nothing, so its reason alone
  # says why.
  defp report_failed(%{event_id: event_id, kind: :refused, reason: reason}, wording) do
    Logger.error(
      "#{wording.event.(event_id)} failed; the next run tries it again: " <>
        "the domain refused it, #{reason}"
    )
  end

  defp report_failed(%{event_id: event_id} = failure, wording) do
    Logger.error(
      "#{wording.event.(event_id)} failed; the next run tries it again: " <>
        Exception.format(failure.kind, failure.reason, failure.stacktrace)
    )
  end
end
