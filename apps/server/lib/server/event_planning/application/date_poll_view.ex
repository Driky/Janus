defmodule Server.EventPlanning.Application.DatePollView do
  @moduledoc """
  A date poll as one reader reads it: the poll with its ballots, its
  tally, which ballots it counts, and the reader's own ballot, nil for a
  reader acting for no Person and for a Person who has not voted in it.

  The tally counts the ballots of the participants on the event's roster
  when the poll is read, or, once the poll is closed, when it closed:
  closing it freezes which ballots it counts
  (`Server.EventPlanning.Domain.DatePoll.tally/2`).
  """

  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @enforce_keys [:poll, :tally, :counted, :own_ballot]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          poll: DatePoll.t(),
          tally: DatePoll.tally(),
          counted: [PersonId.t()],
          own_ballot: Ballot.t() | nil
        }

  @doc """
  `poll` as `reader` reads it, nil for a reader acting for no Person,
  `roster` being the PersonIds of the participants on the event's roster.
  """
  @spec of(DatePoll.t(), [PersonId.t()], PersonId.t() | nil) :: t()
  def of(%DatePoll{} = poll, roster, reader) when is_list(roster) do
    %__MODULE__{
      poll: poll,
      tally: DatePoll.tally(poll, roster),
      counted:
        for(ballot <- poll.ballots, DatePoll.counted?(poll, ballot, roster), do: ballot.person_id),
      own_ballot: DatePoll.own_ballot(poll, reader)
    }
  end

  @doc """
  The current poll of the event `event_id` as stored now and as `reader`
  reads it, or `{:error, :not_found}` while none was ever opened on it.
  `polls` and `participations` implement
  `Server.EventPlanning.Domain.DatePollRepository` and
  `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec read(module(), module(), EventId.t(), PersonId.t() | nil) ::
          {:ok, t()} | {:error, :not_found}
  def read(polls, participations, event_id, reader) do
    with {:ok, poll} <- polls.current(event_id) do
      roster = Enum.map(participations.roster(event_id), & &1.person_id)
      {:ok, of(poll, roster, reader)}
    end
  end

  @doc "Whether the tally of `view` counts `ballot`."
  @spec counted?(t(), Ballot.t()) :: boolean()
  def counted?(%__MODULE__{counted: counted}, %Ballot{person_id: person_id}),
    do: person_id in counted
end
