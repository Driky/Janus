defmodule Server.EventPlanning.Infrastructure.DatePollClosing do
  @moduledoc """
  Stores the close of a date poll in a transaction a repository already
  runs, whatever closes it: the poll's own close
  (`Server.EventPlanning.Infrastructure.EctoDatePollRepository`), or a set
  date or a cancel of its event
  (`Server.EventPlanning.Infrastructure.EctoEventRepository`).

  The caller holds the exclusive lock of the event's row first, taken by
  the statement that advances its Event version, and records the
  `DatePollClosed`. Every write to a poll, a ballot or a participation of
  the event takes that lock too, so of two closes at once the second finds
  the poll closed, the roster read here is the one the poll closes with,
  and no ballot is stored after it is frozen.
  """

  import Ecto.Query

  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.Participation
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
