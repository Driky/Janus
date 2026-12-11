defmodule Server.EventPlanning.Infrastructure.EctoEventRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.EventRepository` over Postgres, in the
  `event_planning` schema. It maps the domain's Event and DraftRequest to
  their records, `EventRecord` and `DraftRequestRecord`, and records the
  domain events of a draft in the outbox, in the same transaction, through
  `Server.DomainEvents.transact/2`.
  """

  @behaviour Server.EventPlanning.Domain.EventRepository

  import Ecto.Query

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventRepository
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title
  alias Server.EventPlanning.Infrastructure.DraftRequestRecord
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.Repo

  # An event's end in UTC, with no time zone: the expression of the index
  # events_scheduled_by_end_index.
  defmacrop ends_at(record) do
    quote do
      fragment(
        "(? AT TIME ZONE 'UTC') + make_interval(mins => ?)",
        unquote(record).starts_at,
        unquote(record).duration_minutes
      )
    end
  end

  # Where a read of the ended scheduled events stopped: the end Postgres
  # computed for the last event read, in UTC with no time zone, and its ID.
  @typep cursor :: {NaiveDateTime.t(), String.t()}

  # The statuses an event is cancelled from: every one before Took place.
  @cancellable [:draft, :gauging_interest, :picking_a_date, :scheduled]

  # The statuses an event takes a place in: every one before Took place,
  # cancelled excluded.
  @takes_a_place [:draft, :gauging_interest, :picking_a_date, :scheduled]

  # The one source of new EventIds: Postgres never makes one up.
  @impl true
  @spec next_id() :: EventId.t()
  def next_id, do: EventId.new!(Uniq.UUID.uuid7())

  # The event, its request and its domain events, in one transaction. The
  # acting Person and the key are the requests' key, so they decide a race
  # between two requests with one key: the insert that comes second waits
  # for the first one's transaction, then skips its row, and this one
  # returns an error, which rolls its transaction back, so the losing event
  # and its EventDrafted are never stored. ON CONFLICT DO NOTHING rather
  # than catching the unique violation keeps the transaction usable until
  # the rollback.
  @impl true
  @spec add_draft(Event.t(), DraftRequest.t(), [struct()]) ::
          :ok | {:error, :idempotency_key_taken}
  def add_draft(%Event{} = event, %DraftRequest{} = request, events) do
    result =
      DomainEvents.transact(fn ->
        Repo.insert!(event_record(event))

        case Repo.insert_all(DraftRequestRecord, [request_row(request)],
               on_conflict: :nothing,
               conflict_target: [:acting_person_id, :idempotency_key]
             ) do
          {1, nil} -> {:ok, :stored, events}
          {0, nil} -> {:error, :idempotency_key_taken}
        end
      end)

    case result do
      {:ok, :stored, _published} -> :ok
      {:error, :idempotency_key_taken} -> {:error, :idempotency_key_taken}
    end
  end

  # The status changes only from a draft, in one conditional statement: of
  # two publishes of one draft at once, the second waits for the first
  # one's row lock, then finds the row no longer a draft, updates nothing
  # and rolls back, so exactly one EventPublished is recorded.
  @impl true
  @spec publish(Event.t(), [struct()]) :: :ok | {:error, :not_a_draft}
  def publish(%Event{} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status == ^:draft

        case Repo.update_all(query,
               set: [
                 status: event.status,
                 forum_channel_id: event.forum_post.forum_channel_id.value,
                 updated_at: DateTime.utc_now()
               ]
             ) do
          {1, nil} -> {:ok, :published, events}
          {0, nil} -> {:error, :not_a_draft}
        end
      end)

    case result do
      {:ok, :published, _published} -> :ok
      {:error, :not_a_draft} -> {:error, :not_a_draft}
    end
  end

  # The status changes only from a status before Took place, cancelled
  # excluded, in one conditional statement: of two cancels of one event at
  # once, the second waits for the first one's row lock, then finds the row
  # cancelled, updates nothing and rolls back, so exactly one
  # EventCancelled is recorded. Only the status changes: a draft cancelled
  # keeps no forum channel, a published event the one fixed at publish.
  # The statement returns the row it changed, so the event answered is the
  # one stored, with the forum channel of a publish that committed since
  # the caller read it.
  @impl true
  @spec cancel(Event.t(), [struct()]) :: {:ok, Event.t()} | {:error, :not_cancellable}
  def cancel(%Event{} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status in ^@cancellable,
            select: record

        case Repo.update_all(query, set: [status: event.status, updated_at: DateTime.utc_now()]) do
          {1, [stored]} -> {:ok, to_domain(stored), events}
          {0, []} -> {:error, :not_cancellable}
        end
      end)

    case result do
      {:ok, cancelled, _published} -> {:ok, cancelled}
      {:error, :not_cancellable} -> {:error, :not_cancellable}
    end
  end

  # The place changes only while the stored event takes one, before Took
  # place and not cancelled, in one conditional statement: a cancel or a
  # marking as took place that committed since the caller read the event
  # leaves the row out, so the place is not written and the transaction
  # rolls back, recording no PlaceSet. Only the place is written, and the
  # statement returns the row it changed, so the event answered is the one
  # stored, with the forum channel of a publish that committed since the
  # caller read it.
  @impl true
  @spec set_place(Event.t(), [struct()]) :: {:ok, Event.t()} | {:error, :place_not_settable}
  def set_place(%Event{} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status in ^@takes_a_place,
            select: record

        case Repo.update_all(query,
               set: [place: event.place && event.place.value, updated_at: DateTime.utc_now()]
             ) do
          {1, [stored]} -> {:ok, to_domain(stored), events}
          {0, []} -> {:error, :place_not_settable}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
      {:error, :place_not_settable} -> {:error, :place_not_settable}
    end
  end

  # The partial index events_scheduled_by_end_index serves it: the
  # expression of the end is the index's, word for word, and the status
  # is the literal of its predicate, not a parameter, so the planner can
  # prove the predicate under a generic plan too, which knows no
  # parameter's value. Each row comes with the end Postgres computed for
  # it, which the cursor keeps, rather than an end rebuilt from the event
  # read: the store, not the domain's copy of it, orders the rows. A row
  # the domain no longer takes is answered as such, with its ID, and the
  # cursor still goes past it, so it never stops a run reading on. `now`
  # is in UTC, whose wall time is the one the ends are computed in.
  @impl true
  @spec ended_scheduled(DateTime.t(), cursor() | nil, pos_integer()) ::
          {[EventRepository.read()], cursor() | nil}
  def ended_scheduled(%DateTime{time_zone: "Etc/UTC"} = now, cursor, limit) do
    naive_now = DateTime.to_naive(now)

    rows =
      from(record in EventRecord,
        where:
          fragment("? = 'scheduled'", record.status) and
            ends_at(record) < type(^naive_now, :naive_datetime_usec),
        order_by: [ends_at(record), record.id],
        limit: ^limit,
        select: {record, ends_at(record)}
      )
      |> after_cursor(cursor)
      |> Repo.all()

    {Enum.map(rows, fn {record, _ends_at} -> read(record) end), last_cursor(rows)}
  end

  # The domain's rules may have changed since the row was written (a rule
  # tightened, a time zone dropped from the time zone database), or the
  # row was written past the repository: whatever mapping it raises names
  # the row.
  defp read(%EventRecord{} = record) do
    {:ok, to_domain(record)}
  rescue
    exception -> {:error, record.id, exception}
  end

  # The first batch starts from the oldest end; a later one goes on past
  # the last event the run read, in the same order.
  defp after_cursor(query, nil), do: query

  defp after_cursor(query, {last_end, event_id}) do
    where(
      query,
      [record],
      fragment(
        "(?, ?) > (?, ?)",
        ends_at(record),
        record.id,
        type(^last_end, :naive_datetime_usec),
        type(^event_id, :binary_id)
      )
    )
  end

  defp last_cursor([]), do: nil

  defp last_cursor(rows) do
    {record, last_end} = List.last(rows)
    {last_end, record.id}
  end

  # The status changes only from scheduled, and only while the stored
  # date is the one the caller read and found ended, in one conditional
  # statement: of two runs marking one
  # event at once (two servers side by side during a rolling deploy), the
  # second waits for the first one's row lock, then finds the row took
  # place, updates nothing and rolls back, so exactly one EventTookPlace
  # is recorded. A cancel that took the row first leaves it cancelled, and
  # a change of its date since the run read it leaves it scheduled. The
  # table's check keeps the start in whole seconds, as EventRecord reads
  # it, so the date read compares equal to the one stored.
  @impl true
  @spec mark_took_place(Event.t(), [struct()]) :: :ok | {:error, :not_scheduled}
  def mark_took_place(%Event{schedule: %Schedule{} = schedule} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where:
              record.id == ^event.id.value and record.status == ^:scheduled and
                record.starts_at == ^schedule.starts_at and
                record.duration_minutes == ^schedule.duration.minutes

        case Repo.update_all(query, set: [status: event.status, updated_at: DateTime.utc_now()]) do
          {1, nil} -> {:ok, :marked, events}
          {0, nil} -> {:error, :not_scheduled}
        end
      end)

    case result do
      {:ok, :marked, _published} -> :ok
      {:error, :not_scheduled} -> {:error, :not_scheduled}
    end
  end

  # The status changes only from Took place, in one conditional statement:
  # of two archivings of one event at once (a replay, two servers side by
  # side during a rolling deploy), the second waits for the first one's
  # row lock, then finds the row done, updates nothing and rolls back, so
  # exactly one EventArchived is recorded.
  @impl true
  @spec archive(Event.t(), [struct()]) :: :ok | {:error, :not_took_place}
  def archive(%Event{} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status == ^:took_place

        case Repo.update_all(query, set: [status: event.status, updated_at: DateTime.utc_now()]) do
          {1, nil} -> {:ok, :archived, events}
          {0, nil} -> {:error, :not_took_place}
        end
      end)

    case result do
      {:ok, :archived, _published} -> :ok
      {:error, :not_took_place} -> {:error, :not_took_place}
    end
  end

  # First writer wins in the statement itself: a row that has a post keeps
  # it, so of two records racing with different posts, the second waits
  # for the first one's row lock, finds a post and updates nothing. The
  # use case reads the event back to learn which post won.
  @impl true
  @spec record_forum_post(EventId.t(), ChannelId.t()) :: :ok
  def record_forum_post(%EventId{value: event_id}, %ChannelId{value: post_id}) do
    query =
      from record in EventRecord,
        where:
          record.id == ^event_id and not is_nil(record.forum_channel_id) and
            is_nil(record.forum_post_id)

    {_count, nil} =
      Repo.update_all(query, set: [forum_post_id: post_id, updated_at: DateTime.utc_now()])

    :ok
  end

  @impl true
  @spec fetch(EventId.t()) :: {:ok, Event.t()} | {:error, :not_found}
  def fetch(%EventId{value: event_id}) do
    case Repo.get(EventRecord, event_id) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  @impl true
  @spec find_draft_request(PersonId.t(), IdempotencyKey.t()) ::
          {:ok, DraftRequest.t()} | {:error, :not_found}
  def find_draft_request(%PersonId{value: person_id}, %IdempotencyKey{value: key}) do
    case Repo.get_by(DraftRequestRecord, acting_person_id: person_id, idempotency_key: key) do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record)}
    end
  end

  # The index on (discord_server_id, inserted_at) serves it. Two drafts in
  # the same microsecond are told apart by their UUIDv7, ordered by time.
  @impl true
  @spec latest_time_zone(DiscordServerId.t()) :: String.t() | nil
  def latest_time_zone(%DiscordServerId{value: discord_server_id}) do
    Repo.one(
      from event in EventRecord,
        where: event.discord_server_id == ^discord_server_id and not is_nil(event.time_zone),
        order_by: [desc: event.inserted_at, desc: event.id],
        limit: 1,
        select: event.time_zone
    )
  end

  # Stored values passed the domain's rules when they were written, so they
  # are trusted here; the read of the ended scheduled events, which a run
  # of the scheduler must get past, answers a row that no longer does.
  defp to_domain(%EventRecord{} = record) do
    %Event{
      id: EventId.new!(record.id),
      discord_server_id: DiscordServerId.new!(record.discord_server_id),
      status: record.status,
      title: Title.new!(record.title),
      description: Description.new!(record.description),
      mode: record.mode,
      schedule: schedule(record),
      place: record.place && Place.new!(record.place),
      organizer_ids: Enum.map(record.organizer_ids, &PersonId.new!/1),
      forum_post: forum_post(record)
    }
  end

  defp to_domain(%DraftRequestRecord{} = record) do
    %DraftRequest{
      acting_person_id: PersonId.new!(record.acting_person_id),
      idempotency_key: IdempotencyKey.new!(record.idempotency_key),
      event_id: EventId.new!(record.event_id),
      discord_server_id: record.discord_server_id,
      title: record.title,
      description: record.description,
      mode: record.mode,
      starts_at: record.starts_at,
      time_zone: record.time_zone,
      duration_minutes: record.duration_minutes,
      drafted_again_from: record.drafted_again_from
    }
  end

  # A draft has no forum channel, and a post only comes with one.
  defp forum_post(%EventRecord{forum_channel_id: nil}), do: nil

  defp forum_post(%EventRecord{forum_channel_id: forum_channel_id, forum_post_id: post_id}) do
    %ForumPostReference{
      forum_channel_id: ChannelId.new!(forum_channel_id),
      post_id: post_id && ChannelId.new!(post_id)
    }
  end

  # The table's check keeps the three columns all null or all set.
  defp schedule(%EventRecord{starts_at: nil, time_zone: nil, duration_minutes: nil}), do: nil

  defp schedule(%EventRecord{starts_at: starts_at} = record) do
    %Schedule{
      starts_at: starts_at,
      time_zone: TimeZone.new!(record.time_zone),
      duration: EventDuration.new!(record.duration_minutes)
    }
  end

  defp event_record(%Event{} = event) do
    struct!(
      %EventRecord{
        id: event.id.value,
        discord_server_id: event.discord_server_id.value,
        status: event.status,
        title: event.title.value,
        description: event.description.value,
        mode: event.mode,
        place: event.place && event.place.value,
        organizer_ids: Enum.map(event.organizer_ids, & &1.value)
      },
      schedule_columns(event.schedule)
    )
  end

  # No schedule is all three columns null, as the table's check wants.
  defp schedule_columns(nil), do: [starts_at: nil, time_zone: nil, duration_minutes: nil]

  defp schedule_columns(%Schedule{} = schedule) do
    [
      starts_at: schedule.starts_at,
      time_zone: schedule.time_zone.name,
      duration_minutes: schedule.duration.minutes
    ]
  end

  defp request_row(%DraftRequest{} = request) do
    %{
      acting_person_id: request.acting_person_id.value,
      idempotency_key: request.idempotency_key.value,
      event_id: request.event_id.value,
      discord_server_id: request.discord_server_id,
      title: request.title,
      description: request.description,
      mode: request.mode,
      starts_at: request.starts_at,
      time_zone: request.time_zone,
      duration_minutes: request.duration_minutes,
      drafted_again_from: request.drafted_again_from,
      inserted_at: DateTime.utc_now()
    }
  end
end
