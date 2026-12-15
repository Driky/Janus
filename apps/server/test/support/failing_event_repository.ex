defmodule Server.EventPlanning.FailingEventRepository do
  @moduledoc """
  The real Postgres repository, except that, in this process:

  - storing the marking of one event as took place, the one the test gave
    `fail_marking/2`, raises, as a statement that fails for that event
    alone would (a deadlock, a statement timeout, a bug in its domain
    events' mapping), or fails as the test says.
  - storing the archiving of one event, the one the test gave
    `fail_archiving/1`, raises, as a statement that fails for that event
    alone would.
  - the reads of the ended scheduled events after the first ones the test
    gave `fail_reading/2` fail as it says, as when Postgres goes away
    between two batches.
  - the reads of the ended scheduled events read at the instant the test
    gave `read_at/1`, not the run's, as a repository whose read disagrees
    with the domain on which events ended would.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.EventRepository

  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @doc """
  Makes this process's marking of the event with the ID call `failure`,
  which raises, throws or exits; by default it raises.
  """
  @spec fail_marking(String.t(), (-> no_return()) | nil) :: :ok
  def fail_marking(event_id, failure \\ nil) do
    Process.put(:failing_event_id, event_id)
    Process.put(:marking_failure, failure)
    :ok
  end

  @impl true
  def mark_took_place(event, events) do
    case {event.id.value == Process.get(:failing_event_id), Process.get(:marking_failure)} do
      {false, _failure} -> EctoEventRepository.mark_took_place(event, events)
      {true, nil} -> raise "marking #{event.id.value} as took place failed"
      {true, failure} -> failure.()
    end
  end

  @doc """
  Lets this process's first `reads` reads of the ended scheduled events
  through, then makes each later one call `failure`, which raises, throws
  or exits.
  """
  @spec fail_reading(non_neg_integer(), (-> no_return())) :: :ok
  def fail_reading(reads, failure) do
    Process.put(:reads_left, reads)
    Process.put(:read_failure, failure)
    :ok
  end

  @doc """
  Makes this process's reads of the ended scheduled events read at
  `instant`, whatever instant the run reads at.
  """
  @spec read_at(DateTime.t()) :: :ok
  def read_at(instant) do
    Process.put(:read_instant, instant)
    :ok
  end

  @impl true
  def ended_scheduled(run_now, cursor, limit) do
    now = Process.get(:read_instant, run_now)

    case Process.get(:reads_left) do
      nil ->
        EctoEventRepository.ended_scheduled(now, cursor, limit)

      0 ->
        Process.get(:read_failure).()

      reads_left ->
        _previous = Process.put(:reads_left, reads_left - 1)
        EctoEventRepository.ended_scheduled(now, cursor, limit)
    end
  end

  @impl true
  def due_for_archiving(now, archiving_delay, cursor, limit),
    do: EctoEventRepository.due_for_archiving(now, archiving_delay, cursor, limit)

  @impl true
  def next_id, do: EctoEventRepository.next_id()

  @impl true
  def add_draft(event, request, events), do: EctoEventRepository.add_draft(event, request, events)

  @impl true
  def publish(event, events), do: EctoEventRepository.publish(event, events)

  @doc "Makes this process's archiving of the event with the ID raise."
  @spec fail_archiving(String.t()) :: :ok
  def fail_archiving(event_id) do
    Process.put(:failing_archive_event_id, event_id)
    :ok
  end

  @impl true
  def archive(event, events) do
    if event.id.value == Process.get(:failing_archive_event_id),
      do: raise("archiving #{event.id.value} failed"),
      else: EctoEventRepository.archive(event, events)
  end

  @impl true
  def cancel(event, closed_poll, events, options),
    do: EctoEventRepository.cancel(event, closed_poll, events, options)

  @impl true
  def set_place(event, events), do: EctoEventRepository.set_place(event, events)

  @impl true
  def set_date(event, closed_poll, events),
    do: EctoEventRepository.set_date(event, closed_poll, events)

  @impl true
  def pick_date(event, closed_poll, chosen_poll, events),
    do: EctoEventRepository.pick_date(event, closed_poll, chosen_poll, events)

  @impl true
  def auto_accept(event, poll, counted, events),
    do: EctoEventRepository.auto_accept(event, poll, counted, events)

  @impl true
  def reschedule(event, from, going, turned_back, events),
    do: EctoEventRepository.reschedule(event, from, going, turned_back, events)

  @impl true
  def record_forum_post(event_id, post_id),
    do: EctoEventRepository.record_forum_post(event_id, post_id)

  @impl true
  def fetch(event_id), do: EctoEventRepository.fetch(event_id)

  @impl true
  def find_by_title(discord_server_id, reader, name, limit),
    do: EctoEventRepository.find_by_title(discord_server_id, reader, name, limit)

  @impl true
  def list_page(discord_server_id, reader, page, limit),
    do: EctoEventRepository.list_page(discord_server_id, reader, page, limit)

  @impl true
  def latest_time_zone(discord_server_id),
    do: EctoEventRepository.latest_time_zone(discord_server_id)

  @impl true
  def find_draft_request(acting_person_id, idempotency_key),
    do: EctoEventRepository.find_draft_request(acting_person_id, idempotency_key)
end
