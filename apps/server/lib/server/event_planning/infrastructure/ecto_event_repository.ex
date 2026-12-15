defmodule Server.EventPlanning.Infrastructure.EctoEventRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.EventRepository` over Postgres, in the
  `event_planning` schema. It maps the domain's Event and DraftRequest to
  their records, `EventRecord` and `DraftRequestRecord`, and records the
  domain events of a draft in the outbox, in the same transaction, through
  `Server.DomainEvents.transact/2`. Every command that records domain
  events about an Event advances its Event version in the statement that
  changes it, under the row's lock, and pairs its domain events with their
  versions (`Server.EventPlanning.Infrastructure.EventVersions`); recording
  the forum post records none, and leaves the version as it is.

  Finding events by title reads a Discord server's events newest drafted
  first, along `events_by_discord_server_index`, and filters them by the
  title, which no B-tree serves: a name that matches few titles reads
  every event of the Discord server, fine at a Discord server's scale. A
  `pg_trgm` GIN index on the title is the step should one grow large.
  """

  @behaviour Server.EventPlanning.Domain.EventRepository

  import Ecto.Query

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventRepository
  alias Server.EventPlanning.Domain.EventScheduled
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title
  alias Server.EventPlanning.Infrastructure.DatePollClosing
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.DraftRequestRecord
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.Infrastructure.EventVersions
  alias Server.EventPlanning.Infrastructure.ParticipationRecord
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

  # The statuses an event takes a date in: published, its date not fixed
  # yet.
  @takes_a_date [:gauging_interest, :picking_a_date]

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
  # the rollback. The event is inserted with the version its domain events
  # produce.
  @impl true
  @spec add_draft(Event.t(), DraftRequest.t(), [struct()]) ::
          :ok | {:error, :idempotency_key_taken}
  def add_draft(%Event{} = event, %DraftRequest{} = request, events) do
    event_version = EventVersions.advance_by(events)

    result =
      DomainEvents.transact(fn ->
        Repo.insert!(%{event_record(event) | version: event_version})

        case Repo.insert_all(DraftRequestRecord, [request_row(request)],
               on_conflict: :nothing,
               conflict_target: [:acting_person_id, :idempotency_key]
             ) do
          {1, nil} -> {:ok, :stored, EventVersions.pair(events, event_version)}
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
  # and rolls back, so exactly one EventPublished is recorded. The
  # statement returns the row it changed, so the event answered is the one
  # stored. It advances the Event version, under the row's lock, and, for a
  # fixed date, which publishing schedules, numbers its schedule with the
  # EventPublished's version: a call for interest's date stays tentative,
  # nobody confirming Going for it, until its date is set.
  @impl true
  @spec publish(Event.t(), [struct()]) :: {:ok, Event.t()} | {:error, :not_a_draft}
  def publish(%Event{} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from(record in EventRecord,
            where: record.id == ^event.id.value and record.status == ^:draft,
            select: record
          )
          |> number_schedule(if event.status == :scheduled, do: :set_by_publishing, else: :kept)

        case Repo.update_all(query,
               set: [
                 status: event.status,
                 forum_channel_id: event.forum_post.forum_channel_id.value,
                 updated_at: DateTime.utc_now()
               ],
               inc: [version: EventVersions.advance_by(events)]
             ) do
          {1, [stored]} -> {:ok, to_domain(stored), EventVersions.pair(events, stored.version)}
          {0, []} -> {:error, :not_a_draft}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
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
  # the caller read it, and the Event version it advanced to, under the
  # row's lock. A cancel given only while a draft changes the status only
  # from a draft, so a publish that committed since the caller read it,
  # which the statement waits for, leaves it nothing to update. Then, under
  # the row's lock, the poll the caller closed is stored closed
  # (`DatePollClosing.store_with_event/2`).
  @impl true
  @spec cancel(Event.t(), DatePoll.t() | nil, [struct()], only_while_draft: boolean()) ::
          {:ok, Event.t()} | {:error, :changed_since_read}
  def cancel(%Event{} = event, closed_poll, events, options) do
    from_statuses =
      if Keyword.fetch!(options, :only_while_draft), do: [:draft], else: @cancellable

    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status in ^from_statuses,
            select: record

        with {1, [stored]} <-
               Repo.update_all(query,
                 set: [status: event.status, updated_at: DateTime.utc_now()],
                 inc: [version: EventVersions.advance_by(events)]
               ),
             :ok <- DatePollClosing.store_with_event(event.id, closed_poll) do
          {:ok, to_domain(stored), EventVersions.pair(events, stored.version)}
        else
          _changed -> {:error, :changed_since_read}
        end
      end)

    case result do
      {:ok, cancelled, _published} -> {:ok, cancelled}
      {:error, :changed_since_read} -> {:error, :changed_since_read}
    end
  end

  # The place changes only while the stored event takes one, before Took
  # place and not cancelled, in one conditional statement: a cancel or a
  # marking as took place that committed since the caller read the event
  # leaves the row out, so the place is not written and the transaction
  # rolls back, recording no PlaceSet. Only the place is written, and the
  # statement returns the row it changed, so the event answered is the one
  # stored, with the forum channel of a publish that committed since the
  # caller read it, and the Event version it advanced to, under the row's
  # lock.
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
               set: [place: event.place && event.place.value, updated_at: DateTime.utc_now()],
               inc: [version: EventVersions.advance_by(events)]
             ) do
          {1, [stored]} -> {:ok, to_domain(stored), EventVersions.pair(events, stored.version)}
          {0, []} -> {:error, :place_not_settable}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
      {:error, :place_not_settable} -> {:error, :place_not_settable}
    end
  end

  # The poll the caller closed is stored closed with it
  # (`DatePollClosing.store_with_event/2`).
  @impl true
  @spec set_date(Event.t(), DatePoll.t() | nil, [struct()]) ::
          {:ok, Event.t()} | {:error, :changed_since_read}
  def set_date(%Event{} = event, closed_poll, events),
    do:
      store_scheduled(event, events, fn ->
        DatePollClosing.store_with_event(event.id, closed_poll)
      end)

  # As a set date, and the poll picked from keeps the date option chosen,
  # provided it is still the event's current poll, the one with the last
  # ID: an opening takes the event row's lock too, so none commits after
  # this check. That no poll is open does not tell: one opened since the
  # caller read the poll may be closed already.
  @impl true
  @spec pick_date(Event.t(), DatePoll.t() | nil, DatePoll.t(), [struct()]) ::
          {:ok, Event.t()} | {:error, :changed_since_read}
  def pick_date(%Event{} = event, closed_poll, %DatePoll{} = chosen_poll, events) do
    store_scheduled(event, events, fn ->
      with :ok <- DatePollClosing.store_with_event(event.id, closed_poll),
           do: store_choice(chosen_poll)
    end)
  end

  defp store_choice(%DatePoll{} = poll) do
    opened_since =
      from record in DatePollRecord,
        where: record.event_id == ^poll.event_id.value and record.id > ^poll.id.value

    if Repo.exists?(opened_since),
      do: {:error, :changed_since_read},
      else: write_choice(poll)
  end

  defp write_choice(%DatePoll{} = poll) do
    {1, nil} =
      Repo.update_all(
        from(record in DatePollRecord, where: record.id == ^poll.id.value),
        set: [chosen_option_id: poll.chosen_option_id.value, updated_at: DateTime.utc_now()]
      )

    :ok
  end

  # As a pick that closes the poll, with no check that the poll is still the
  # current one: it is open until this transaction closes it, and no poll is
  # opened on an event that has one open. The one an older server leaves
  # open behind a later one has auto-accept off, which that server does not
  # know.
  @impl true
  @spec auto_accept(Event.t(), DatePoll.t(), [Ballot.t()], [struct(), ...]) ::
          {:ok, Event.t()} | {:error, :changed_since_read}
  def auto_accept(%Event{} = event, %DatePoll{} = poll, counted, events) do
    store_scheduled(event, events, fn ->
      with :ok <- DatePollClosing.store_counting(poll, counted), do: write_choice(poll)
    end)
  end

  # The status and the schedule change only while the stored event takes a
  # date, gauging interest or picking a date, in one conditional
  # statement: of two set dates or picks of one event at once, the second
  # waits for the first one's row lock, then finds the row scheduled,
  # updates nothing and rolls back, so exactly one EventScheduled is
  # recorded; a cancel or any other write that moved the status on since
  # the caller read the event leaves the row out the same way, and is
  # never overwritten. Then, under the row's lock, `store_polls` stores
  # what the command does to the event's polls, or refuses it. The
  # statement returns the row it changed, so the event answered is the one
  # stored, and the Event version it advanced to, under the row's lock,
  # numbering the schedule it sets with its EventScheduled's, which a
  # DatePollClosed or a DateChosen may precede: the bot asks to confirm
  # only for the EventScheduled with that number.
  defp store_scheduled(event, events, store_polls) do
    result =
      DomainEvents.transact(fn ->
        query =
          from(record in EventRecord,
            where: record.id == ^event.id.value and record.status in ^@takes_a_date,
            select: record
          )
          |> number_schedule(:changed_since_publishing, position(events, EventScheduled))

        with {1, [stored]} <-
               Repo.update_all(query,
                 set:
                   [
                     status: event.status,
                     date_set: event.date_set,
                     updated_at: DateTime.utc_now()
                   ] ++ schedule_columns(event.schedule),
                 inc: [version: EventVersions.advance_by(events)]
               ),
             :ok <- store_polls.() do
          {:ok, to_domain(stored), EventVersions.pair(events, stored.version)}
        else
          _changed -> {:error, :changed_since_read}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
      {:error, :changed_since_read} -> {:error, :changed_since_read}
    end
  end

  # The schedule changes only while the stored event is scheduled with
  # the date the caller read, in one conditional statement that advances
  # the Event version and takes the row's exclusive lock until the
  # transaction ends. A change of a participation of the same event takes
  # that lock first too (`EctoParticipationRepository`), so once it is
  # held the participations Going can no longer change: the reschedule
  # stores only when they are exactly those the caller read, and the
  # participations it turned back are stored as it left them, keeping when
  # they joined the roster. A cancel, the marking as took place, another
  # reschedule or a change of a participant's Going committed since the
  # caller read the event leaves the row out, or the Going ones differ:
  # the transaction then rolls back, recording nothing and turning nobody
  # back, and the caller decides again from what is stored. The statement
  # returns the row it changed, so the event answered is the one stored,
  # its schedule numbered with the Event version of its EventRescheduled,
  # the first domain event it records, when it moves the moment people
  # confirm for: a change of time zone alone keeps the number it had.
  @impl true
  @spec reschedule(Event.t(), Schedule.t(), [PersonId.t()], [Participation.t()], [struct()]) ::
          {:ok, Event.t()} | {:error, :changed_since_read}
  def reschedule(%Event{} = event, %Schedule{} = from, going, turned_back, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from(record in EventRecord,
            where:
              record.id == ^event.id.value and record.status == ^:scheduled and
                record.starts_at == ^from.starts_at and
                record.time_zone == ^from.time_zone.name and
                record.duration_minutes == ^from.duration.minutes,
            select: record
          )
          |> number_schedule(moved_or_kept(from, event.schedule))

        case Repo.update_all(query,
               set: [updated_at: DateTime.utc_now()] ++ schedule_columns(event.schedule),
               inc: [version: EventVersions.advance_by(events)]
             ) do
          {1, [stored]} -> store_turned_back(stored, going, turned_back, events)
          {0, []} -> {:error, :changed_since_read}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
      {:error, :changed_since_read} -> {:error, :changed_since_read}
    end
  end

  # Those Going are read under the event row's lock, so they hold until
  # the transaction ends; then each participation turned back takes the
  # status the reschedule left it in.
  defp store_turned_back(stored, going, turned_back, events) do
    going_now =
      Repo.all(
        from participation in ParticipationRecord,
          where: participation.event_id == ^stored.id and participation.status == ^:going,
          select: participation.person_id
      )

    if Enum.sort(going_now) == Enum.sort(Enum.map(going, & &1.value)) do
      now = DateTime.utc_now()

      for {status, participations} <- Enum.group_by(turned_back, & &1.status) do
        person_ids = Enum.map(participations, & &1.person_id.value)

        Repo.update_all(
          from(participation in ParticipationRecord,
            where: participation.event_id == ^stored.id and participation.person_id in ^person_ids
          ),
          set: [status: status, updated_at: now]
        )
      end

      {:ok, to_domain(stored), EventVersions.pair(events, stored.version)}
    else
      {:error, :changed_since_read}
    end
  end

  # A reschedule changes the date when it moves the moment people confirm
  # for; a change of time zone alone keeps it.
  defp moved_or_kept(from, to),
    do: if(Schedule.same_moment?(from, to), do: :kept, else: :changed_since_publishing)

  # Numbers the schedule a command sets with the Event version of the
  # domain event that sets it, the first one it records unless `position`,
  # counted from 1, says otherwise: the row's version before the statement
  # advances it, plus that position, as Postgres reads every column of an
  # UPDATE's SET from the row as it was. With it, whether a change after
  # publishing set it: a publish that schedules the event sets the date it
  # was drafted with, a date set or a reschedule that moves the moment
  # changes it. A command that keeps the moment, a call for interest
  # published or a change of time zone alone, writes neither.
  defp number_schedule(query, set_by, position \\ 1)

  defp number_schedule(query, :kept, _position), do: query

  defp number_schedule(query, :set_by_publishing, position) do
    update(query, [record],
      set: [
        schedule_event_version: record.version + ^position,
        date_changed_since_publishing: false
      ]
    )
  end

  defp number_schedule(query, :changed_since_publishing, position) do
    update(query, [record],
      set: [
        schedule_event_version: record.version + ^position,
        date_changed_since_publishing: true
      ]
    )
  end

  # The position, from 1, of the domain event of the type `module` among
  # those a command records.
  defp position(events, module), do: Enum.find_index(events, &is_struct(&1, module)) + 1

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

  # The instant a run's archiving delay has passed for an event is the
  # instant it took place plus the delay: compared the other way round,
  # the event is due when it took place before `now` less the delay, as
  # the domain decides it.
  @impl true
  @spec due_for_archiving(DateTime.t(), non_neg_integer(), cursor() | nil, pos_integer()) ::
          {[EventRepository.read()], cursor() | nil}
  def due_for_archiving(%DateTime{time_zone: "Etc/UTC"} = now, archiving_delay, cursor, limit) do
    due_before = DateTime.add(now, -archiving_delay, :millisecond)

    rows =
      from(record in EventRecord,
        where:
          fragment("? = 'took_place'", record.status) and
            record.took_place_at < ^due_before,
        order_by: [record.took_place_at, record.id],
        limit: ^limit,
        select: {record, record.took_place_at}
      )
      |> after_took_place_cursor(cursor)
      |> Repo.all()

    {Enum.map(rows, fn {record, _took_place_at} -> read(record) end), last_cursor(rows)}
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

  defp after_took_place_cursor(query, nil), do: query

  defp after_took_place_cursor(query, {last_took_place_at, event_id}) do
    where(
      query,
      [record],
      fragment(
        "(?, ?) > (?, ?)",
        record.took_place_at,
        record.id,
        type(^last_took_place_at, :utc_datetime_usec),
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
  # same statement advances the Event version, under the row's lock. The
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
                record.duration_minutes == ^schedule.duration.minutes,
            select: record.version

        case Repo.update_all(query,
               set: [
                 status: event.status,
                 took_place_at: event.took_place_at,
                 updated_at: DateTime.utc_now()
               ],
               inc: [version: EventVersions.advance_by(events)]
             ) do
          {1, [event_version]} -> {:ok, :marked, EventVersions.pair(events, event_version)}
          {0, []} -> {:error, :not_scheduled}
        end
      end)

    case result do
      {:ok, :marked, _published} -> :ok
      {:error, :not_scheduled} -> {:error, :not_scheduled}
    end
  end

  # The status changes only from Took place, in one conditional statement:
  # of two archivings of one event at once (the archiving jobs of two
  # servers side by side during a rolling deploy), the second waits for the first one's
  # row lock, then finds the row done, updates nothing and rolls back, so
  # exactly one EventArchived is recorded. The same statement advances the
  # Event version, under the row's lock.
  @impl true
  @spec archive(Event.t(), [struct()]) :: :ok | {:error, :not_took_place}
  def archive(%Event{} = event, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status == ^:took_place,
            select: record.version

        case Repo.update_all(query,
               set: [status: event.status, updated_at: DateTime.utc_now()],
               inc: [version: EventVersions.advance_by(events)]
             ) do
          {1, [event_version]} -> {:ok, :archived, EventVersions.pair(events, event_version)}
          {0, []} -> {:error, :not_took_place}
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

  # The index events_by_discord_server_index, the Discord server then the
  # ID, serves it, read backward so it stops at the limit; the title and
  # the visibility filter its rows. The
  # name is what a member typed, so Ecto does not log the query, whose
  # debug line would carry it; its telemetry event is still sent.
  @impl true
  @spec find_by_title(DiscordServerId.t(), PersonId.t() | nil, String.t(), pos_integer()) ::
          [Event.t()]
  def find_by_title(discord_server_id, reader, name, limit) do
    contains_name = "%" <> escape_like(name) <> "%"

    discord_server_id
    |> visible_in(reader, dynamic([event], ilike(event.title, ^contains_name)))
    |> order_by([event], desc: event.id)
    |> limit(^limit)
    |> Repo.all(log: false)
    |> Enum.map(&to_domain/1)
  end

  # Each page reads one event more than the limit, which says whether
  # events lie beyond it on the side it reads towards; nothing the reader
  # may see lies between a cursor and the page read from it, so what lies
  # beyond on the cursor's side is whatever the reader may see from the
  # cursor on. The index of the events by Discord server and ID serves
  # every read, in either direction. Each page is one statement, so one
  # snapshot at any isolation level, inside a caller's transaction or not:
  # a page from a cursor reads its events and checks what lies beyond the
  # cursor in a UNION ALL of the two reads, and what the page says lies
  # beyond it is what lay beyond it when it was read.
  @impl true
  @spec list_page(DiscordServerId.t(), PersonId.t(), EventRepository.page(), pos_integer()) ::
          EventRepository.event_page()
  def list_page(discord_server_id, reader, :first, limit) do
    {events, has_older} =
      discord_server_id
      |> page_read(reader, dynamic(true), :desc, limit)
      |> Repo.all()
      |> Enum.map(&to_domain/1)
      |> Enum.split(limit)

    %{events: events, has_older: has_older != [], has_newer: false}
  end

  def list_page(discord_server_id, reader, {:older_than, %EventId{value: cursor}}, limit) do
    {events, has_older, has_newer} =
      read_from_cursor(discord_server_id, reader, cursor, :desc, limit)

    %{events: events, has_older: has_older, has_newer: has_newer}
  end

  # Read oldest first from the cursor, so the page is the events right
  # before it, then turned newest first.
  def list_page(discord_server_id, reader, {:newer_than, %EventId{value: cursor}}, limit) do
    {events, has_newer, has_older} =
      read_from_cursor(discord_server_id, reader, cursor, :asc, limit)

    %{events: Enum.reverse(events), has_older: has_older, has_newer: has_newer}
  end

  # At most `limit + 1` events in the ID's `direction`: the page, and
  # whether more lie beyond it.
  defp page_read(discord_server_id, reader, condition, direction, limit) do
    discord_server_id
    |> visible_in(reader, condition)
    |> order_by([event], [{^direction, event.id}])
    |> limit(^(limit + 1))
  end

  # The page past `cursor` in the ID's `direction`, at most `limit`
  # events, whether more lie beyond it, and whether any event the reader
  # may see lies on the cursor's side, from the cursor on, read in one
  # statement: a UNION ALL of the page's read and the check, each in a
  # subquery that keeps its own order and limit. The check reads from the
  # cursor outward, the other way, so the index serves it and it stops at
  # the first event the reader may see; unordered, the planner may scan
  # the Discord server's events in another index's order instead,
  # reaching those beyond the cursor last. The union promises no order,
  # so its rows are told apart by the side of the cursor they lie on,
  # comparing IDs as strings, which in their canonical lowercase form
  # order as Postgres orders UUIDs, and the page's put back in order.
  defp read_from_cursor(discord_server_id, reader, cursor, direction, limit) do
    page = page_read(discord_server_id, reader, past(cursor, direction), direction, limit)

    cursor_side =
      discord_server_id
      |> visible_in(reader, up_to(cursor, direction))
      |> order_by([event], [{^opposite(direction), event.id}])
      |> limit(1)

    {page_rows, cursor_side_rows} =
      from(event in subquery(page))
      |> union_all(^from(event in subquery(cursor_side)))
      |> Repo.all()
      |> Enum.split_with(&past?(&1.id, cursor, direction))

    {events, beyond} =
      page_rows
      |> Enum.sort_by(& &1.id, direction)
      |> Enum.map(&to_domain/1)
      |> Enum.split(limit)

    {events, beyond != [], cursor_side_rows != []}
  end

  defp past(cursor, :desc), do: dynamic([event], event.id < ^cursor)
  defp past(cursor, :asc), do: dynamic([event], event.id > ^cursor)

  defp up_to(cursor, :desc), do: dynamic([event], event.id >= ^cursor)
  defp up_to(cursor, :asc), do: dynamic([event], event.id <= ^cursor)

  defp past?(id, cursor, :desc), do: id < cursor
  defp past?(id, cursor, :asc), do: id > cursor

  defp opposite(:desc), do: :asc
  defp opposite(:asc), do: :desc

  # The events of the Discord server the reader may see that meet
  # `condition`, which every read of a Discord server's events starts
  # from, so they all apply one rule. The index of the events by Discord
  # server and ID, `(discord_server_id, id)`, serves the equality and the
  # ordering; see the plan tests.
  defp visible_in(%DiscordServerId{value: discord_server_id}, reader, condition) do
    EventRecord
    |> where(^dynamic([event], event.discord_server_id == ^discord_server_id and ^condition))
    |> where(^visible_to(reader))
  end

  # ILIKE reads % and _ as wildcards and the backslash as its escape
  # character: each is escaped, so the name matches only itself.
  defp escape_like(name), do: String.replace(name, ["\\", "%", "_"], &("\\" <> &1))

  # Event.visible_to?/2 in SQL: an event was published exactly when it has
  # a forum channel, which every reader sees, while a draft, cancelled or
  # not, is seen by its organizers only, and by no reader acting for no
  # Person.
  defp visible_to(nil = _reader), do: dynamic([event], not is_nil(event.forum_channel_id))

  defp visible_to(%PersonId{value: person_id}),
    do:
      dynamic(
        [event],
        not is_nil(event.forum_channel_id) or
          type(^person_id, :binary_id) in event.organizer_ids
      )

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
      forum_post: forum_post(record),
      date_set: record.date_set,
      schedule_event_version: record.schedule_event_version,
      date_changed_since_publishing: record.date_changed_since_publishing,
      took_place_at: record.took_place_at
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
        organizer_ids: Enum.map(event.organizer_ids, & &1.value),
        date_set: event.date_set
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
