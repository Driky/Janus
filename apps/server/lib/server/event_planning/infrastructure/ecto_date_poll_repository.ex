defmodule Server.EventPlanning.Infrastructure.EctoDatePollRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.DatePollRepository` over Postgres, in the
  `event_planning` schema. It maps the domain's DatePoll, its date
  options and its ballots to their records, `DatePollRecord`,
  `DateOptionRecord`, `BallotRecord` and `BallotAnswerRecord`, and
  records the domain events of an opening, a vote, a bump or a close in
  the outbox, in the same transaction, through
  `Server.DomainEvents.transact/2`. A date poll's domain events are about
  its Event: the opening, the vote, the bump and the close advance the Event
  version in their first statement, which changes or checks the event
  under the row's lock, and pair their domain events with their versions
  (`Server.EventPlanning.Infrastructure.EventVersions`).
  """

  @behaviour Server.EventPlanning.Domain.DatePollRepository

  import Ecto.Query

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.DatePollRepository
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Infrastructure.BallotAnswerRecord
  alias Server.EventPlanning.Infrastructure.BallotRecord
  alias Server.EventPlanning.Infrastructure.DateOptionRecord
  alias Server.EventPlanning.Infrastructure.DatePollClosing
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.EventPlanning.Infrastructure.EventVersions
  alias Server.EventPlanning.Infrastructure.ParticipationRecord
  alias Server.Repo

  # The statuses an event takes a poll in: published, its date not fixed
  # yet. Whether one picking a date has a poll still open, the insert of
  # the poll decides.
  @takes_a_poll [:gauging_interest, :picking_a_date]

  # The one source of new DatePollIds and DateOptionIds: Postgres never
  # makes one up.
  @impl true
  @spec next_id() :: DatePollId.t()
  def next_id, do: DatePollId.new!(Uniq.UUID.uuid7())

  @impl true
  @spec next_option_id() :: DateOptionId.t()
  def next_option_id, do: DateOptionId.new!(Uniq.UUID.uuid7())

  # The event changes only while it still takes a poll, in one conditional
  # statement that clears its schedule and advances its Event version,
  # under the row's lock: a pick, a set date, a cancel or any other write that
  # moved the status on since the caller read the event leaves the row
  # out. Then, under that lock, which every opening takes, the poll must be
  # the one with the last ID of the event's: the current poll is read by it
  # (`current/1`), and the caller took this poll's ID before the lock, so
  # another opening may have stored a later one meanwhile. Then the poll is
  # inserted, unless the event has a poll open,
  # which the unique index of the open polls decides: of two openings of
  # one event at once, the second waits for the first one's row lock,
  # finds the event picking a date, then meets the first one's open poll
  # in the index and stores nothing. ON CONFLICT DO NOTHING rather than
  # catching the unique violation keeps the transaction usable until the
  # rollback, which either refusal causes, so the event is left as it was
  # and exactly one DatePollOpened is recorded. The index is checked
  # against what is committed, where a subquery of the event's statement
  # would read the snapshot it took before it waited for the lock.
  @impl true
  @spec open(Event.t(), DatePoll.t(), [struct()]) ::
          {:ok, DatePoll.t()} | {:error, :not_openable | :overtaken}
  def open(%Event{} = event, %DatePoll{} = poll, events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^event.id.value and record.status in ^@takes_a_poll,
            select: record.version

        with {1, [event_version]} <-
               Repo.update_all(query,
                 set: [
                   status: event.status,
                   starts_at: nil,
                   time_zone: nil,
                   duration_minutes: nil,
                   updated_at: DateTime.utc_now()
                 ],
                 inc: [version: EventVersions.advance_by(events)]
               ),
             false <- overtaken?(poll),
             {1, nil} <- insert_poll(poll) do
          {_stored, nil} =
            Repo.insert_all(DateOptionRecord, Enum.map(poll.options, &option_row(poll, &1)))

          {:ok, poll, EventVersions.pair(events, event_version)}
        else
          {0, _nothing} -> {:error, :not_openable}
          true -> {:error, :overtaken}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
      {:error, refusal} -> {:error, refusal}
    end
  end

  # The index of the polls by event and ID serves it.
  defp overtaken?(poll) do
    Repo.exists?(
      from record in DatePollRecord,
        where: record.event_id == ^poll.event_id.value and record.id > ^poll.id.value
    )
  end

  defp insert_poll(poll) do
    Repo.insert_all(DatePollRecord, [poll_row(poll)],
      on_conflict: :nothing,
      conflict_target: {:unsafe_fragment, ~s|("event_id") WHERE status = 'open'|}
    )
  end

  # The index of the polls by event and ID serves it, read backward to the
  # first row: the poll opened last has the highest ID, as `open/3` checks.
  @impl true
  @spec current(EventId.t()) :: {:ok, DatePoll.t()} | {:error, :not_found}
  def current(%EventId{value: event_id}) do
    poll =
      Repo.one(
        from poll in DatePollRecord,
          where: poll.event_id == ^event_id,
          order_by: [desc: poll.id],
          limit: 1
      )

    case poll do
      nil -> {:error, :not_found}
      record -> {:ok, to_domain(record, contents([record.id]))}
    end
  end

  # The unique index of the open polls by event serves it.
  @impl true
  @spec open_on(EventId.t()) :: DatePoll.t() | nil
  def open_on(%EventId{value: event_id}) do
    poll =
      Repo.one(
        from poll in DatePollRecord,
          where: poll.event_id == ^event_id and fragment("? = 'open'", poll.status)
      )

    case poll do
      nil -> nil
      record -> to_domain(record, contents([record.id]))
    end
  end

  # The partial index of the open polls by deadline serves it, whose
  # predicate the query names with the literal status. The deadlines are
  # stored in whole seconds and compared to the instant as it is, as the
  # domain compares them.
  @impl true
  @spec due_to_close(DateTime.t(), DatePollRepository.cursor() | nil, pos_integer()) ::
          {[DatePollRepository.read()], DatePollRepository.cursor() | nil}
  def due_to_close(%DateTime{time_zone: "Etc/UTC"} = now, cursor, limit) do
    records =
      from(poll in DatePollRecord,
        join: event in EventRecord,
        on: event.id == poll.event_id and event.status == :picking_a_date,
        where:
          fragment("? = 'open'", poll.status) and
            poll.deadline_at < type(^now, :utc_datetime_usec),
        order_by: [poll.deadline_at, poll.id],
        limit: ^limit
      )
      |> after_cursor(cursor)
      |> Repo.all()

    batch(records)
  end

  # The domain's rule on which polls a bump is due for, in SQL, so a run
  # reads only those. A poll's latest bump instant at or before now is as
  # many whole days before its deadline as there are days left to it, a
  # started one counting whole; the interval is in seconds, as a day of
  # Postgres is not always 24 hours. The open polls whose deadline is still
  # to come are read along the partial index of `due_to_close/3`.
  @impl true
  @spec due_to_bump(DateTime.t(), DatePollRepository.cursor() | nil, pos_integer()) ::
          {[DatePollRepository.read()], DatePollRepository.cursor() | nil}
  def due_to_bump(%DateTime{time_zone: "Etc/UTC"} = now, cursor, limit) do
    ahead =
      from poll in DatePollRecord,
        join: event in EventRecord,
        on: event.id == poll.event_id and event.status == :picking_a_date,
        where:
          fragment("? = 'open'", poll.status) and
            poll.deadline_at > type(^now, :utc_datetime_usec),
        select: %{
          id: poll.id,
          days_left:
            fragment(
              "ceil(extract(epoch FROM ? - ?) / ?)",
              poll.deadline_at,
              type(^now, :utc_datetime_usec),
              type(^DatePoll.bump_day_s(), :integer)
            )
        }

    records =
      from(poll in DatePollRecord,
        join: ahead in subquery(ahead),
        on: ahead.id == poll.id,
        cross_lateral_join:
          bump in fragment(
            "SELECT ? - ? * make_interval(secs => ?) AS due_at",
            poll.deadline_at,
            ahead.days_left,
            type(^DatePoll.bump_day_s(), :integer)
          ),
        where:
          (poll.bump_every_day or ahead.days_left <= ^DatePoll.last_bump_days()) and
            bump.due_at >= ^DateTime.add(now, -DatePoll.bump_grace_s(), :second) and
            bump.due_at >=
              fragment(
                "? + make_interval(secs => ?)",
                poll.opened_at,
                type(^DatePoll.bump_day_s(), :integer)
              ) and
            (is_nil(poll.last_bump_at) or poll.last_bump_at < bump.due_at),
        order_by: [poll.deadline_at, poll.id],
        limit: ^limit
      )
      |> after_cursor(cursor)
      |> Repo.all()

    batch(records)
  end

  # The polls of the records read, with the cursor of the last.
  defp batch(records) do
    contents = contents(Enum.map(records, & &1.id))
    {Enum.map(records, &read(&1, contents)), last_cursor(records)}
  end

  defp after_cursor(query, nil), do: query

  defp after_cursor(query, {last_deadline, poll_id}) do
    where(
      query,
      [poll],
      fragment(
        "(?, ?) > (?, ?)",
        poll.deadline_at,
        poll.id,
        type(^last_deadline, :utc_datetime),
        type(^poll_id, :binary_id)
      )
    )
  end

  defp last_cursor([]), do: nil

  defp last_cursor(records) do
    record = List.last(records)
    {record.deadline_at, record.id}
  end

  # The domain's rules may have changed since the poll was written, or it
  # was written past the repository: whatever mapping it raises names the
  # event it was opened on.
  defp read(%DatePollRecord{} = record, contents) do
    {:ok, to_domain(record, contents)}
  rescue
    exception -> {:error, record.event_id, exception}
  end

  # The close and its domain event, in one transaction, which starts as a
  # vote does: one UPDATE that checks the event still picks a date and
  # advances its Event version, under the row's exclusive lock until the
  # transaction ends. Then the poll closes only while it is open
  # (`DatePollClosing.store/1`): of two closes of one poll at once (two
  # servers side by side during a rolling deploy), the second waits for the
  # first one's lock, finds the poll closed and rolls back, so exactly one
  # DatePollClosed is recorded.
  @impl true
  @spec close(DatePoll.t(), [struct(), ...]) :: :ok | {:error, :not_open}
  def close(%DatePoll{status: :closed} = poll, [_first | _more] = events) do
    while_picking(poll, events, fn -> DatePollClosing.store(poll) end, :not_open)
  end

  # As a close, whose tally must count the ballots the caller decided from:
  # they are compared under the event row's lock, which every vote and every
  # change of the roster takes too.
  @impl true
  @spec close_counting(DatePoll.t(), [Ballot.t()], [struct(), ...]) ::
          :ok | {:error, :changed_since_read}
  def close_counting(%DatePoll{status: :closed} = poll, counted, [_first | _more] = events) do
    while_picking(
      poll,
      events,
      fn -> DatePollClosing.store_counting(poll, counted) end,
      :changed_since_read
    )
  end

  # The bump and its domain event, in one transaction, which starts as a
  # close does, under the event row's lock: of two runs bumping one poll at
  # once (two servers side by side during a rolling deploy), the second
  # waits for the first one's lock, finds the poll bumped for that instant
  # and rolls back, so exactly one DatePollBumpDue is recorded for it.
  @impl true
  @spec bump(DatePoll.t(), [struct(), ...]) :: :ok | {:error, :not_due}
  def bump(
        %DatePoll{status: :open, last_bump_at: %DateTime{}} = poll,
        [_first | _more] = events
      ) do
    while_picking(poll, events, fn -> store_bump(poll) end, :not_due)
  end

  defp store_bump(%DatePoll{last_bump_at: bump_at} = poll) do
    not_bumped =
      from record in DatePollRecord,
        where:
          record.id == ^poll.id.value and record.status == :open and
            (is_nil(record.last_bump_at) or record.last_bump_at < ^bump_at)

    case Repo.update_all(not_bumped,
           set: [last_bump_at: bump_at, updated_at: DateTime.utc_now()]
         ) do
      {1, nil} -> :ok
      {0, nil} -> {:error, :not_due}
    end
  end

  # Records `events`, about the event of `poll`, with the change `store`
  # makes to the poll, all or nothing, provided the event still picks a
  # date, which its UPDATE checks as it advances the Event version and
  # takes the row's lock. Refused with `refusal` when it does not, or when
  # `store` refuses with it.
  defp while_picking(poll, events, store, refusal) do
    result =
      DomainEvents.transact(fn ->
        event =
          from record in EventRecord,
            where: record.id == ^poll.event_id.value and record.status == :picking_a_date,
            select: record.version

        with {1, [event_version]} <-
               Repo.update_all(event, inc: [version: EventVersions.advance_by(events)]),
             :ok <- store.() do
          {:ok, :stored, EventVersions.pair(events, event_version)}
        else
          {0, []} -> {:error, refusal}
          {:error, ^refusal} -> {:error, refusal}
        end
      end)

    case result do
      {:ok, :stored, _published} -> :ok
      {:error, ^refusal} -> {:error, refusal}
    end
  end

  # The date options and the ballots of the polls with the IDs, as stored,
  # each by its poll: three reads, however many the polls. The indexes
  # that start with the poll serve them.
  defp contents(poll_ids) do
    options =
      Repo.all(
        from option in DateOptionRecord,
          where: option.date_poll_id in ^poll_ids,
          order_by: [option.starts_at, option.id]
      )

    ballots =
      Repo.all(
        from ballot in BallotRecord,
          where: ballot.date_poll_id in ^poll_ids,
          order_by: [ballot.first_cast_at, ballot.person_id]
      )

    answers =
      Repo.all(
        from answer in BallotAnswerRecord,
          join: option in DateOptionRecord,
          on: option.id == answer.option_id,
          where: answer.date_poll_id in ^poll_ids,
          order_by: [option.starts_at, option.id]
      )

    %{
      options: Enum.group_by(options, & &1.date_poll_id),
      ballots: Enum.group_by(ballots, & &1.date_poll_id),
      answers: Enum.group_by(answers, &{&1.date_poll_id, &1.person_id})
    }
  end

  # The vote and its domain events, in one transaction, which starts as
  # every command on an event does: one UPDATE that checks the event
  # still picks a date and advances its Event version, under the row's
  # exclusive lock until the transaction ends. A close, a pick, a set
  # date, a cancel and every change of a participation update that row too, so
  # each of them committed either before this lock was taken, and the
  # reads that follow see it, or waits for this transaction. The reads
  # then check what the vote was decided on: the poll still open, the
  # Person still on the roster, and their stored ballot the one the
  # caller read, so of two votes of theirs racing, the second is decided
  # again. Any of them failing rolls the version back.
  @impl true
  @spec cast(DatePoll.t(), Ballot.t(), Ballot.t() | nil, [struct(), ...]) ::
          :ok | {:error, :stale}
  def cast(%DatePoll{} = poll, %Ballot{} = ballot, previous, [_first | _more] = events) do
    result =
      DomainEvents.transact(fn ->
        query =
          from record in EventRecord,
            where: record.id == ^poll.event_id.value and record.status == :picking_a_date,
            select: record.version

        with {1, [event_version]} <-
               Repo.update_all(query, inc: [version: EventVersions.advance_by(events)]),
             true <- open?(poll),
             true <- on_roster?(poll.event_id, ballot.person_id),
             true <- stored_ballot(poll, ballot.person_id) == previous do
          store_ballot(poll, ballot)
          {:ok, :stored, EventVersions.pair(events, event_version)}
        else
          _stale -> {:error, :stale}
        end
      end)

    case result do
      {:ok, :stored, _published} -> :ok
      {:error, :stale} -> {:error, :stale}
    end
  end

  defp open?(%DatePoll{id: %DatePollId{value: poll_id}}),
    do:
      Repo.exists?(
        from poll in DatePollRecord, where: poll.id == ^poll_id and poll.status == :open
      )

  defp on_roster?(%EventId{value: event_id}, %PersonId{value: person_id}),
    do:
      Repo.exists?(
        from participation in ParticipationRecord,
          where:
            participation.event_id == ^event_id and participation.person_id == ^person_id and
              participation.status in ^Participation.roster_statuses()
      )

  defp stored_ballot(%DatePoll{} = poll, %PersonId{} = person_id) do
    answers =
      Repo.all(
        from answer in BallotAnswerRecord,
          join: option in DateOptionRecord,
          on: option.id == answer.option_id,
          where: answer.date_poll_id == ^poll.id.value and answer.person_id == ^person_id.value,
          order_by: [option.starts_at, option.id],
          select: {answer.option_id, answer.answer}
      )

    case answers do
      [] ->
        nil

      answers ->
        %Ballot{
          person_id: person_id,
          answers:
            Enum.map(answers, fn {option_id, answer} -> {DateOptionId.new!(option_id), answer} end)
        }
    end
  end

  # The ballot's row keeps the instant its Person first voted; its
  # answers, one per date option of the poll, are written over in place.
  defp store_ballot(%DatePoll{} = poll, %Ballot{} = ballot) do
    now = DateTime.utc_now()

    {1, nil} =
      Repo.insert_all(
        BallotRecord,
        [
          %{
            date_poll_id: poll.id.value,
            person_id: ballot.person_id.value,
            first_cast_at: now,
            inserted_at: now,
            updated_at: now
          }
        ],
        on_conflict: [set: [updated_at: now]],
        conflict_target: [:date_poll_id, :person_id]
      )

    rows =
      for {option_id, answer} <- ballot.answers do
        %{
          date_poll_id: poll.id.value,
          person_id: ballot.person_id.value,
          option_id: option_id.value,
          answer: answer
        }
      end

    {_stored, nil} =
      Repo.insert_all(BallotAnswerRecord, rows,
        on_conflict: {:replace, [:answer]},
        conflict_target: [:date_poll_id, :person_id, :option_id]
      )

    :ok
  end

  # Stored values passed the domain's rules when they were written, so
  # they are trusted here; a read for the scheduler, which must get past a
  # row that no longer does, answers it as such (`read/2`).
  defp to_domain(%DatePollRecord{} = record, contents) do
    ballots = Map.get(contents.ballots, record.id, [])

    %DatePoll{
      id: DatePollId.new!(record.id),
      event_id: EventId.new!(record.event_id),
      status: record.status,
      closed_reason: record.closed_reason,
      opened_at: record.opened_at,
      deadline_at: record.deadline_at,
      duration: EventDuration.new!(record.duration_minutes),
      time_zone: TimeZone.new!(record.time_zone),
      bump_every_day: record.bump_every_day,
      auto_accept: record.auto_accept,
      chosen_option_id: record.chosen_option_id && DateOptionId.new!(record.chosen_option_id),
      options:
        for(
          option <- Map.get(contents.options, record.id, []),
          do: %DateOption{id: DateOptionId.new!(option.id), starts_at: option.starts_at}
        ),
      ballots: Enum.map(ballots, &ballot(&1, contents.answers)),
      counted_at_close: counted_at_close(record, ballots),
      last_bump_at: record.last_bump_at
    }
  end

  defp ballot(%BallotRecord{} = record, answers) do
    %Ballot{
      person_id: PersonId.new!(record.person_id),
      answers:
        for(
          answer <- Map.fetch!(answers, {record.date_poll_id, record.person_id}),
          do: {DateOptionId.new!(answer.option_id), answer.answer}
        )
    }
  end

  # The voters whose ballots the close froze as counted; none is frozen
  # while the poll is open.
  defp counted_at_close(%DatePollRecord{status: :open}, _ballots), do: nil

  defp counted_at_close(%DatePollRecord{status: :closed}, ballots),
    do: for(%BallotRecord{counted: true} = ballot <- ballots, do: PersonId.new!(ballot.person_id))

  defp poll_row(%DatePoll{} = poll) do
    now = DateTime.utc_now()

    %{
      id: poll.id.value,
      event_id: poll.event_id.value,
      status: poll.status,
      closed_reason: poll.closed_reason,
      opened_at: poll.opened_at,
      deadline_at: poll.deadline_at,
      duration_minutes: poll.duration.minutes,
      time_zone: poll.time_zone.name,
      bump_every_day: poll.bump_every_day,
      auto_accept: poll.auto_accept,
      chosen_option_id: poll.chosen_option_id && poll.chosen_option_id.value,
      inserted_at: now,
      updated_at: now
    }
  end

  defp option_row(%DatePoll{} = poll, %DateOption{} = option),
    do: %{id: option.id.value, date_poll_id: poll.id.value, starts_at: option.starts_at}
end
