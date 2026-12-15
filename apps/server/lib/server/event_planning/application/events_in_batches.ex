defmodule Server.EventPlanning.Application.EventsInBatches do
  @moduledoc """
  Changes, one at a time, every event a read of the repository finds, a
  batch at a time, for the use cases the scheduler runs, where no Person
  acts: the marking of the events that ended as took place
  (`MarkEventsTookPlace`), the archiving of the events whose archiving
  delay has passed (`ArchiveDueEvents`), the closing of the open date
  polls whose deadline has passed (`CloseDatePollsAtDeadline`) and the
  bump of those a bump is due for (`BumpDatePolls`), which both read and
  change the open poll of each event, the one it has, in the event's
  place.

  A run reads the events a batch at a time, each batch from the cursor
  where the one before stopped, until a batch reads fewer than its size,
  and changes each event in a transaction of its own. One whose change
  fails (it raises, throws or exits, or the domain refuses it, which a
  repository that reads as the domain does never makes it), or that is
  stored as the domain no longer takes it, so the repository could not
  read it, does not stop the others: it is reported in the outcome, with
  what it failed with, or the refusal's reason, for the caller to log, and
  stays as it is, so the next run reads it again; the paging past it
  keeps this run from reading it over and over. A failure the caller's
  `stops_run?` accepts, such as the database being away, stops the run
  there instead, as does a read that fails: the outcome then still
  reports what the run changed before, with the failure that stopped it,
  so nothing committed goes unreported.
  """

  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollRepository
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventRepository

  @typedoc """
  What failed in a run: the ID of the event whose change failed, or nil
  for a read of the events, and what it raised, threw or exited with,
  with the stacktrace, for the caller to log (none for an event the
  repository could not read, which only names it with what its mapping
  raised); or the ID of an event the domain refused to change (`kind`
  `:refused`), with the refusal's reason, one of `refusal`, which no
  stacktrace goes with. A use case names the reasons its domain refuses
  with.
  """
  @type failure(refusal) ::
          %{
            event_id: String.t() | nil,
            kind: :error | :exit | :throw,
            reason: term(),
            stacktrace: Exception.stacktrace()
          }
          | %{event_id: String.t(), kind: :refused, reason: refusal}

  @typedoc "What failed in a run, whatever the domain refused with (see `t:failure/1`)."
  @type failure :: failure(atom())

  @typedoc """
  What a run did: how many events it changed, the ones it could not, and
  the failure that stopped it before it read every event, nil when none
  did.
  """
  @type outcome :: %{
          changed: non_neg_integer(),
          failed: [failure()],
          stopped_by: failure() | nil
        }

  @typedoc """
  Reads at most the given number of events, from the first, or past the
  cursor the read before answered, and answers them with the cursor of
  the last one read, nil when it read none.
  """
  @type read ::
          (EventRepository.cursor() | DatePollRepository.cursor() | nil, pos_integer() ->
             {[EventRepository.read() | DatePollRepository.read()],
              EventRepository.cursor() | DatePollRepository.cursor() | nil})

  @typedoc """
  Changes one event, or its open poll, as read, and stores the change:
  `:changed` once stored,
  `:skipped` when the store found the event changed since the read
  (another run, or another command, took it first) and stored nothing, or
  `{:refused, reason}` when the domain refused the change.
  """
  @type change :: (Event.t() | DatePoll.t() -> :changed | :skipped | {:refused, atom()})

  @doc """
  Runs `change` over every event `read` finds, reading at most
  `batch_size` events at a time.

  `stops_run?` is given the kind and the reason of each event whose
  change failed: one it accepts, such as the database being away, which
  every event after it would meet too, stops the run there, as its
  `stopped_by`, rather than being reported in `failed` and gone past.
  """
  @spec run(read(), change(), pos_integer(), (:error | :exit | :throw, term() -> boolean())) ::
          outcome()
  def run(read, change, batch_size, stops_run?) do
    outcome = %{changed: 0, failed: [], stopped_by: nil}
    change_batches(read, change, batch_size, stops_run?, nil, outcome)
  end

  defp change_batches(read, change, batch_size, stops_run?, cursor, outcome) do
    case read_batch(read, cursor, batch_size) do
      {:ok, {batch, cursor}} ->
        outcome =
          Enum.reduce_while(batch, outcome, &tally(change_one(change, &1), &2, stops_run?))

        if outcome.stopped_by || length(batch) < batch_size,
          do: finish(outcome),
          else: change_batches(read, change, batch_size, stops_run?, cursor, outcome)

      {:stopped, failure} ->
        finish(%{outcome | stopped_by: failure})
    end
  end

  defp finish(outcome), do: %{outcome | failed: Enum.reverse(outcome.failed)}

  # A read that fails (it raises, throws or exits) stops the run, which
  # cannot go on without it; the events changed before stay changed, and
  # the outcome says so.
  defp read_batch(read, cursor, batch_size) do
    {:ok, read.(cursor, batch_size)}
  catch
    kind, reason ->
      {:stopped, %{event_id: nil, kind: kind, reason: reason, stacktrace: __STACKTRACE__}}
  end

  defp tally(:changed, outcome, _stops_run?),
    do: {:cont, %{outcome | changed: outcome.changed + 1}}

  defp tally(:skipped, outcome, _stops_run?), do: {:cont, outcome}

  defp tally({:failed, %{kind: :refused} = refusal}, outcome, _stops_run?),
    do: {:cont, %{outcome | failed: [refusal | outcome.failed]}}

  defp tally({:failed, failure}, outcome, stops_run?) do
    if stops_run?.(failure.kind, failure.reason),
      do: {:halt, %{outcome | stopped_by: failure}},
      else: {:cont, %{outcome | failed: [failure | outcome.failed]}}
  end

  # An event stored as the domain no longer takes it is reported as
  # failed, with what its mapping raised, which no stacktrace of this run
  # goes with.
  defp change_one(_change, {:error, event_id, exception}),
    do: {:failed, %{event_id: event_id, kind: :error, reason: exception, stacktrace: []}}

  # The repository's read and the domain agree on which events to change,
  # so the domain refuses an event only when a repository reads otherwise:
  # that event is reported as failed, with the refusal's reason.
  defp change_one(change, {:ok, read}) do
    case change.(read) do
      {:refused, reason} -> {:failed, %{event_id: event_id(read), kind: :refused, reason: reason}}
      changed_or_skipped -> changed_or_skipped
    end
  catch
    kind, reason ->
      {:failed,
       %{event_id: event_id(read), kind: kind, reason: reason, stacktrace: __STACKTRACE__}}
  end

  defp event_id(%Event{id: event_id}), do: event_id.value
  defp event_id(%DatePoll{event_id: event_id}), do: event_id.value
end
