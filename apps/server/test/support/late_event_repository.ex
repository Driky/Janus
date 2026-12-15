defmodule Server.EventPlanning.LateEventRepository do
  @moduledoc """
  The real Postgres repository, except where the other request of a race
  commits just after this one read:

  - a process's first lookup of a draft request finds none, as if the
    other request committed just after it looked: the draft that follows
    then meets the key in the table and is refused. Later lookups read the
    table.
  - a process's first cancel first runs the competing write the test gave
    `compete_before_cancel/1`, as if the other request committed between
    the use case's read of the event and its cancel. Later cancels, and a
    process that gave none, cancel at once.
  - a process's first set of a place first runs the competing write the
    test gave `compete_before_set_place/1`, as if the other request
    committed between the use case's read of the event and its set.
  - a process's first set of a date first runs the competing write the
    test gave `compete_before_set_date/1`, as if the other request
    committed between the use case's read of the event and its set.
  - a process's first pick of a date first runs the competing write the
    test gave `compete_before_pick_date/1`, as if the other request
    committed between the use case's read of the event and its poll and its
    pick.
  - a process's first auto-accept of a date first runs the competing write
    the test gave `compete_before_auto_accept/1`, as if the other request
    committed between the job's read of the event, its poll and its roster
    and its store.
  - a process's first reschedule first runs the competing write the test
    gave `compete_before_reschedule/1`, as if the other request committed
    between the use case's read of the event and those Going and its
    reschedule.
  - a process's first marking of an event as took place first runs the
    competing write the test gave `compete_before_mark/1`, as if the other
    request committed between the run's read of the event and its mark.
  - a process's first archiving first runs the competing write the test
    gave `compete_before_archive/1`, as if the other archiving committed
    between the run's read of the event and its archiving.
  - a process's first fetch of an event, once the test gave
    `compete_after_fetch/1` a competing write, runs it just after the read,
    as if the other request committed between the use case's read of the
    event and whatever it does next. Later fetches read the table.
  - a process's second fetch of an event, once the test gave
    `compete_before_second_fetch/1` a competing write, runs it just
    before the read, as if the other request committed between the use
    case's first read and its second. Other fetches read the table.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.EventRepository

  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @impl true
  def next_id, do: EctoEventRepository.next_id()

  @impl true
  def add_draft(event, request, events), do: EctoEventRepository.add_draft(event, request, events)

  @impl true
  def publish(event, events), do: EctoEventRepository.publish(event, events)

  @doc "Commits `write` before this process's next archiving, once."
  @spec compete_before_archive((-> term())) :: :ok
  def compete_before_archive(write) do
    Process.put(:competing_archive_write, write)
    :ok
  end

  @impl true
  def archive(event, events) do
    case Process.delete(:competing_archive_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.archive(event, events)
  end

  @doc "Commits `write` before this process's next cancel, once."
  @spec compete_before_cancel((-> term())) :: :ok
  def compete_before_cancel(write) do
    Process.put(:competing_write, write)
    :ok
  end

  @impl true
  def cancel(event, closed_poll, events, options) do
    case Process.delete(:competing_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.cancel(event, closed_poll, events, options)
  end

  @impl true
  def ended_scheduled(now, cursor, limit),
    do: EctoEventRepository.ended_scheduled(now, cursor, limit)

  @impl true
  def due_for_archiving(now, archiving_delay, cursor, limit),
    do: EctoEventRepository.due_for_archiving(now, archiving_delay, cursor, limit)

  @doc "Commits `write` before this process's next marking as took place, once."
  @spec compete_before_mark((-> term())) :: :ok
  def compete_before_mark(write) do
    Process.put(:competing_mark_write, write)
    :ok
  end

  @impl true
  def mark_took_place(event, events) do
    case Process.delete(:competing_mark_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.mark_took_place(event, events)
  end

  @doc "Commits `write` before this process's next set of a place, once."
  @spec compete_before_set_place((-> term())) :: :ok
  def compete_before_set_place(write) do
    Process.put(:competing_set_place_write, write)
    :ok
  end

  @impl true
  def set_place(event, events) do
    case Process.delete(:competing_set_place_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.set_place(event, events)
  end

  @doc "Commits `write` before this process's next set of a date, once."
  @spec compete_before_set_date((-> term())) :: :ok
  def compete_before_set_date(write) do
    Process.put(:competing_set_date_write, write)
    :ok
  end

  @impl true
  def set_date(event, closed_poll, events) do
    case Process.delete(:competing_set_date_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.set_date(event, closed_poll, events)
  end

  @doc "Commits `write` before this process's next pick of a date, once."
  @spec compete_before_pick_date((-> term())) :: :ok
  def compete_before_pick_date(write) do
    Process.put(:competing_pick_date_write, write)
    :ok
  end

  @impl true
  def pick_date(event, closed_poll, chosen_poll, events) do
    case Process.delete(:competing_pick_date_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.pick_date(event, closed_poll, chosen_poll, events)
  end

  @doc "Commits `write` before this process's next auto-accept of a date, once."
  @spec compete_before_auto_accept((-> term())) :: :ok
  def compete_before_auto_accept(write) do
    Process.put(:competing_auto_accept_write, write)
    :ok
  end

  @impl true
  def auto_accept(event, poll, counted, events) do
    case Process.delete(:competing_auto_accept_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.auto_accept(event, poll, counted, events)
  end

  @doc "Commits `write` before this process's next reschedule, once."
  @spec compete_before_reschedule((-> term())) :: :ok
  def compete_before_reschedule(write) do
    Process.put(:competing_reschedule_write, write)
    :ok
  end

  @impl true
  def reschedule(event, from, going, turned_back, events) do
    case Process.delete(:competing_reschedule_write) do
      nil -> :ok
      write -> write.()
    end

    EctoEventRepository.reschedule(event, from, going, turned_back, events)
  end

  @impl true
  def record_forum_post(event_id, post_id),
    do: EctoEventRepository.record_forum_post(event_id, post_id)

  @doc "Commits `write` just after this process's next fetch of an event, once."
  @spec compete_after_fetch((-> term())) :: :ok
  def compete_after_fetch(write) do
    Process.put(:competing_fetch_write, write)
    :ok
  end

  @doc "Commits `write` just before this process's second fetch of an event, once."
  @spec compete_before_second_fetch((-> term())) :: :ok
  def compete_before_second_fetch(write) do
    Process.put(:competing_second_fetch_write, write)
    :ok
  end

  @impl true
  def fetch(event_id) do
    fetches = Process.get(:fetches, 0) + 1
    Process.put(:fetches, fetches)

    with 2 <- fetches,
         write when write != nil <- Process.delete(:competing_second_fetch_write),
         do: write.()

    fetched = EctoEventRepository.fetch(event_id)

    case Process.delete(:competing_fetch_write) do
      nil -> :ok
      write -> write.()
    end

    fetched
  end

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
  def find_draft_request(acting_person_id, idempotency_key) do
    if Process.put(:looked_once?, true) do
      EctoEventRepository.find_draft_request(acting_person_id, idempotency_key)
    else
      {:error, :not_found}
    end
  end
end
