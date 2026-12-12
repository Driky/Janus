defmodule Server.EventPlanning.Application.ArchiveDueEvents do
  @moduledoc """
  Archives the events that took place whose archiving delay has passed
  since they were marked as took place, for the scheduler: no Person acts.
  Each event becomes Done and records `EventArchived` in the same
  transaction, by `Server.EventPlanning.Domain.Event.archive/3`, from
  which the bot gives its post the Done tag, then closes and locks it.

  The delay is what leaves room to record remaining expenses once the
  event is over. "Settled, or no money involved": the Expenses and
  Settlement context is not built yet, so no expense is ever recorded and
  every event that took place has none. This use case therefore archives
  every event that took place once its delay has passed, and checks no
  ledger; the stories of expenses add the condition, an event with
  expenses going on to Settling up instead.

  A run reads the events due through the repository a batch at a time,
  the one marked first first, and archives each in a transaction of its
  own, by `EventsInBatches`: one whose archiving fails, or that is stored
  as the domain no longer takes it, does not stop the others and stays
  took place, so the next run reads it again; the database away, or a
  read that fails, stops the run, whose outcome still reports what it
  archived before. Nothing but the stored event decides, so an event left
  took place by a run that failed, or by a server that stopped, is
  archived by the next run that reads it.

  The repository stores an archiving only while the stored event still
  took place, in one conditional statement under the row's lock that
  advances the Event version: an event another run archived first (two
  servers side by side during a rolling deploy) is skipped, recording
  nothing, and counts neither as archived nor as failed.
  """

  alias Server.EventPlanning.Application.EventsInBatches
  alias Server.EventPlanning.Domain.Event

  @typedoc """
  What failed in a run (see `EventsInBatches.failure/0`); the domain
  refuses to archive an event whose archiving delay has not passed, or
  that did not take place.
  """
  @type failure ::
          %{
            event_id: String.t() | nil,
            kind: :error | :exit | :throw,
            reason: term(),
            stacktrace: Exception.stacktrace()
          }
          | %{event_id: String.t(), kind: :refused, reason: :not_due | :not_took_place}

  @typedoc """
  What a run did: how many events it archived, the ones it could not, and
  the failure that stopped it before it read every event due, nil when
  none did.
  """
  @type outcome :: %{
          archived: non_neg_integer(),
          failed: [failure()],
          stopped_by: failure() | nil
        }

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant, in UTC, with `archiving_delay`, in milliseconds, reading at
  most `batch_size` events at a time.

  `stops_run?` is given the kind and the reason of each event whose
  archiving failed: one it accepts, such as the database being away,
  stops the run there, as its `stopped_by`. By default none stops it.
  """
  @spec run(
          module(),
          DateTime.t(),
          non_neg_integer(),
          pos_integer(),
          (:error | :exit | :throw, term() -> boolean())
        ) :: outcome()
  def run(
        events,
        %DateTime{time_zone: "Etc/UTC"} = now,
        archiving_delay,
        batch_size,
        stops_run? \\ &never_stops_run?/2
      ) do
    outcome =
      EventsInBatches.run(
        &events.due_for_archiving(now, archiving_delay, &1, &2),
        &archive(events, &1, now, archiving_delay),
        batch_size,
        stops_run?
      )

    %{archived: outcome.changed, failed: outcome.failed, stopped_by: outcome.stopped_by}
  end

  defp never_stops_run?(_kind, _reason), do: false

  defp archive(events, event, now, archiving_delay) do
    case Event.archive(event, now, archiving_delay) do
      {:ok, archived, recorded} -> store(events, archived, recorded)
      {:error, reason} -> {:refused, reason}
    end
  end

  # Another archiving stored its own first, between the read and the
  # write (two servers side by side during a rolling deploy): the
  # repository stored nothing, so the event records one EventArchived.
  defp store(events, archived, recorded) do
    case events.archive(archived, recorded) do
      :ok -> :changed
      {:error, :not_took_place} -> :skipped
    end
  end
end
