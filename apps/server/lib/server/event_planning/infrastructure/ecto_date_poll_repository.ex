defmodule Server.EventPlanning.Infrastructure.EctoDatePollRepository do
  @moduledoc """
  `Server.EventPlanning.Domain.DatePollRepository` over Postgres, in the
  `event_planning` schema. It maps the domain's DatePoll, its date
  options and its ballots to their records, `DatePollRecord`,
  `DateOptionRecord`, `BallotRecord` and `BallotAnswerRecord`, and
  records the domain events of an opening or a vote in the outbox, in
  the same transaction, through `Server.DomainEvents.transact/2`. A date
  poll's domain events are about its Event: the opening and the vote
  advance the Event version in their first statement, which changes or
  checks the event under the row's lock, and pair their domain events
  with their versions (`Server.EventPlanning.Infrastructure.EventVersions`).
  """

  @behaviour Server.EventPlanning.Domain.DatePollRepository

  import Ecto.Query

  alias Server.DomainEvents
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Infrastructure.BallotAnswerRecord
  alias Server.EventPlanning.Infrastructure.BallotRecord
  alias Server.EventPlanning.Infrastructure.DateOptionRecord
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
  # under the row's lock: a set date, a cancel or any other write that
  # moved the status on since the caller read the event leaves the row
  # out. Then the poll is inserted, unless the event has a poll open,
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
          {:ok, DatePoll.t()} | {:error, :not_openable}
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
             {1, nil} <- insert_poll(poll) do
          {_stored, nil} =
            Repo.insert_all(DateOptionRecord, Enum.map(poll.options, &option_row(poll, &1)))

          {:ok, poll, EventVersions.pair(events, event_version)}
        else
          {0, _nothing} -> {:error, :not_openable}
        end
      end)

    case result do
      {:ok, stored, _published} -> {:ok, stored}
      {:error, :not_openable} -> {:error, :not_openable}
    end
  end

  defp insert_poll(poll) do
    Repo.insert_all(DatePollRecord, [poll_row(poll)],
      on_conflict: :nothing,
      conflict_target: {:unsafe_fragment, ~s|("event_id") WHERE status = 'open'|}
    )
  end

  # The index of the polls by event and ID serves it, read backward to the
  # first row: the poll opened last has the highest ID, a UUIDv7.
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
      record -> {:ok, to_domain(record, options(record.id), ballots(record.id))}
    end
  end

  # The primary keys, which start with the poll, serve both reads.
  defp ballots(poll_id) do
    answers =
      Repo.all(
        from answer in BallotAnswerRecord,
          join: option in DateOptionRecord,
          on: option.id == answer.option_id,
          where: answer.date_poll_id == ^poll_id,
          order_by: [option.starts_at, option.id],
          select: {answer.person_id, answer.option_id, answer.answer}
      )
      |> Enum.group_by(&elem(&1, 0), fn {_person_id, option_id, answer} ->
        {DateOptionId.new!(option_id), answer}
      end)

    Repo.all(
      from ballot in BallotRecord,
        where: ballot.date_poll_id == ^poll_id,
        order_by: [ballot.first_cast_at, ballot.person_id],
        select: ballot.person_id
    )
    |> Enum.map(&%Ballot{person_id: PersonId.new!(&1), answers: Map.fetch!(answers, &1)})
  end

  # The vote and its domain events, in one transaction, which starts as
  # every command on an event does: one UPDATE that checks the event
  # still picks a date and advances its Event version, under the row's
  # exclusive lock until the transaction ends. A close, a set date, a
  # cancel and every change of a participation update that row too, so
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

  defp options(poll_id) do
    Repo.all(
      from option in DateOptionRecord,
        where: option.date_poll_id == ^poll_id,
        order_by: [option.starts_at, option.id]
    )
  end

  # Stored values passed the domain's rules when they were written, so
  # they are trusted here.
  defp to_domain(%DatePollRecord{} = record, options, ballots) do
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
      chosen_option_id: record.chosen_option_id && DateOptionId.new!(record.chosen_option_id),
      options:
        Enum.map(options, &%DateOption{id: DateOptionId.new!(&1.id), starts_at: &1.starts_at}),
      ballots: ballots
    }
  end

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
      chosen_option_id: poll.chosen_option_id && poll.chosen_option_id.value,
      inserted_at: now,
      updated_at: now
    }
  end

  defp option_row(%DatePoll{} = poll, %DateOption{} = option),
    do: %{id: option.id.value, date_poll_id: poll.id.value, starts_at: option.starts_at}
end
