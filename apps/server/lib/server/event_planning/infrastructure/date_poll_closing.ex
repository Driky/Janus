defmodule Server.EventPlanning.Infrastructure.DatePollClosing do
  @moduledoc """
  Stores the close of a date poll in a transaction a repository already
  runs, whatever closes it: the poll's own close
  (`Server.EventPlanning.Infrastructure.EctoDatePollRepository`), or a
  pick, a set date or a cancel of its event
  (`Server.EventPlanning.Infrastructure.EctoEventRepository`).

  The caller holds the exclusive lock of the event's row first, taken by
  the statement that advances its Event version, and records the
  `DatePollClosed`. Every write to a poll, a ballot or a participation of
  the event takes that lock too, so of two closes at once the second finds
  the poll closed, the roster read here is the one the poll closes with,
  and no ballot is stored after it is frozen.
  """

  import Ecto.Query

  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Infrastructure.BallotAnswerRecord
  alias Server.EventPlanning.Infrastructure.BallotRecord
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.EventPlanning.Infrastructure.ParticipationRecord
  alias Server.Repo

  @doc """
  Stores that `poll`, closed by the domain, is closed and why, and whether
  its tally counts each of its ballots from then on, as its Person is on
  the event's roster or not. Refused (`:not_open`), nothing being stored,
  when the stored poll is closed already.
  """
  @spec store(DatePoll.t()) :: :ok | {:error, :not_open}
  def store(%DatePoll{status: :closed} = poll) do
    open_poll =
      from record in DatePollRecord,
        where: record.id == ^poll.id.value and record.status == :open

    case Repo.update_all(open_poll,
           set: [
             status: poll.status,
             closed_reason: poll.closed_reason,
             updated_at: DateTime.utc_now()
           ]
         ) do
      {1, nil} -> freeze_ballots(poll)
      {0, nil} -> {:error, :not_open}
    end
  end

  @doc """
  Stores the close of `poll` as `store/1` does, provided the ballots its
  tally counts from then on are exactly `counted`, the ones the caller
  decided from, in any order. Refused (`:changed_since_read`) when they are
  not, a vote or a change of the roster having committed since the caller
  read them, and when the stored poll is closed already: the caller rolls
  back, storing nothing.
  """
  @spec store_counting(DatePoll.t(), [Ballot.t()]) :: :ok | {:error, :changed_since_read}
  def store_counting(%DatePoll{} = poll, counted) do
    with :ok <- store(poll),
         true <- counted_answers(poll) == answers(counted) do
      :ok
    else
      _closed_or_other_ballots -> {:error, :changed_since_read}
    end
  end

  # The ballots frozen as counted, answer by answer, as a set: their order
  # decides nothing.
  defp counted_answers(%DatePoll{id: %DatePollId{value: poll_id}}) do
    MapSet.new(
      Repo.all(
        from answer in BallotAnswerRecord,
          join: ballot in BallotRecord,
          on: ballot.date_poll_id == answer.date_poll_id and ballot.person_id == answer.person_id,
          where: answer.date_poll_id == ^poll_id and ballot.counted,
          select: {answer.person_id, answer.option_id, answer.answer}
      )
    )
  end

  defp answers(ballots) do
    for ballot <- ballots,
        {option_id, answer} <- ballot.answers,
        into: MapSet.new(),
        do: {ballot.person_id.value, option_id.value, answer}
  end

  @doc """
  Stores the close of `closed_poll`, the open poll a pick, a set date or
  a cancel of the event `event_id` closed, as `store/1` does, or nothing
  when it is nil: the event had no open poll. Refused
  (`:changed_since_read`), nothing being stored, when the store
  disagrees: the poll was closed since it was read, or, for nil, one was
  opened.
  """
  @spec store_with_event(EventId.t(), DatePoll.t() | nil) :: :ok | {:error, :changed_since_read}
  def store_with_event(%EventId{value: event_id}, nil) do
    open_poll =
      from record in DatePollRecord,
        where: record.event_id == ^event_id and record.status == :open

    if Repo.exists?(open_poll), do: {:error, :changed_since_read}, else: :ok
  end

  def store_with_event(%EventId{} = event_id, %DatePoll{event_id: event_id} = closed_poll) do
    with {:error, :not_open} <- store(closed_poll), do: {:error, :changed_since_read}
  end

  defp freeze_ballots(%DatePoll{id: %DatePollId{value: poll_id}, event_id: event_id}) do
    on_roster =
      Repo.all(
        from participation in ParticipationRecord,
          where:
            participation.event_id == ^event_id.value and
              participation.status in ^Participation.roster_statuses(),
          select: participation.person_id
      )

    {_frozen, nil} =
      Repo.update_all(
        from(ballot in BallotRecord,
          where: ballot.date_poll_id == ^poll_id,
          update: [set: [counted: ballot.person_id in ^on_roster]]
        ),
        []
      )

    :ok
  end
end
