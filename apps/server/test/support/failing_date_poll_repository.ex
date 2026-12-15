defmodule Server.EventPlanning.FailingDatePollRepository do
  @moduledoc """
  The real Postgres repository of date polls, except that, in this
  process:

  - storing the close of one event's poll, the event the test gave
    `fail_closing/2`, raises, as a statement that fails for that poll
    alone would, or fails as the test says; storing the bump of one, the
    event the test gave `fail_bumping/2`, does alike.
  - the reads of the polls due to close or to bump after the first ones the
    test gave `fail_reading/2` fail as it says, as when Postgres goes away
    between two batches.
  - those reads read at the instant the test gave `read_at/1`, not the
    run's, as a repository whose read disagrees with the domain on which
    polls are due would.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.DatePollRepository

  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository

  @doc """
  Makes this process's close of the poll of the event with the ID call
  `failure`, which raises, throws or exits; by default it raises.
  """
  @spec fail_closing(String.t(), (-> no_return()) | nil) :: :ok
  def fail_closing(event_id, failure \\ nil) do
    Process.put(:failing_event_id, event_id)
    Process.put(:closing_failure, failure)
    :ok
  end

  @impl true
  def close(poll, events),
    do: unless_failing(poll, fn -> EctoDatePollRepository.close(poll, events) end)

  @impl true
  def close_counting(poll, counted, events) do
    unless_failing(poll, fn -> EctoDatePollRepository.close_counting(poll, counted, events) end)
  end

  defp unless_failing(poll, close) do
    case {poll.event_id.value == Process.get(:failing_event_id), Process.get(:closing_failure)} do
      {false, _failure} -> close.()
      {true, nil} -> raise "closing the date poll of event #{poll.event_id.value} failed"
      {true, failure} -> failure.()
    end
  end

  @doc """
  Lets this process's first `reads` reads of the polls due to close or to
  bump through, then makes each later one call `failure`, which raises, throws
  or exits.
  """
  @spec fail_reading(non_neg_integer(), (-> no_return())) :: :ok
  def fail_reading(reads, failure) do
    Process.put(:reads_left, reads)
    Process.put(:read_failure, failure)
    :ok
  end

  @doc """
  Makes this process's reads of the polls due to close or to bump read at
  `instant`, whatever instant the run reads at.
  """
  @spec read_at(DateTime.t()) :: :ok
  def read_at(instant) do
    Process.put(:read_instant, instant)
    :ok
  end

  @impl true
  def due_to_close(run_now, cursor, limit),
    do: read(run_now, &EctoDatePollRepository.due_to_close(&1, cursor, limit))

  @impl true
  def due_to_bump(run_now, cursor, limit),
    do: read(run_now, &EctoDatePollRepository.due_to_bump(&1, cursor, limit))

  # Reads with `read_at`, given the instant to read at, unless the test's
  # reads ran out.
  defp read(run_now, read_at) do
    now = Process.get(:read_instant, run_now)

    case Process.get(:reads_left) do
      nil ->
        read_at.(now)

      0 ->
        Process.get(:read_failure).()

      reads_left ->
        _previous = Process.put(:reads_left, reads_left - 1)
        read_at.(now)
    end
  end

  @impl true
  def next_id, do: EctoDatePollRepository.next_id()

  @impl true
  def next_option_id, do: EctoDatePollRepository.next_option_id()

  @impl true
  def open(event, poll, events), do: EctoDatePollRepository.open(event, poll, events)

  @impl true
  def cast(poll, ballot, previous, events),
    do: EctoDatePollRepository.cast(poll, ballot, previous, events)

  @impl true
  def current(event_id), do: EctoDatePollRepository.current(event_id)

  @impl true
  def open_on(event_id), do: EctoDatePollRepository.open_on(event_id)

  @doc """
  Makes this process's bump of the poll of the event with the ID call
  `failure`, which raises, throws or exits; by default it raises.
  """
  @spec fail_bumping(String.t(), (-> no_return()) | nil) :: :ok
  def fail_bumping(event_id, failure \\ nil) do
    Process.put(:failing_bump_event_id, event_id)
    Process.put(:bump_failure, failure)
    :ok
  end

  @impl true
  def bump(poll, events) do
    case {poll.event_id.value == Process.get(:failing_bump_event_id), Process.get(:bump_failure)} do
      {false, _failure} -> EctoDatePollRepository.bump(poll, events)
      {true, nil} -> raise "bumping the date poll of event #{poll.event_id.value} failed"
      {true, failure} -> failure.()
    end
  end
end
