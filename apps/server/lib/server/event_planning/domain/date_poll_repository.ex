defmodule Server.EventPlanning.Domain.DatePollRepository do
  @moduledoc """
  Where date polls are kept, with their date options. The infrastructure
  layer implements it over Postgres; the use cases reach storage only
  through it.
  """

  alias Server.EventPlanning.Domain.AvailabilityChanged
  alias Server.EventPlanning.Domain.AvailabilitySubmitted
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollBumpDue
  alias Server.EventPlanning.Domain.DatePollClosed
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.DatePollOpened
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId

  @doc "A new, unused DatePollId, so a poll has its ID before it is stored."
  @callback next_id() :: DatePollId.t()

  @doc "A new, unused DateOptionId, so a date option has its ID before it is stored."
  @callback next_option_id() :: DateOptionId.t()

  @doc """
  Stores the opening of a poll: the poll with its date options, the new
  status of its event, which picks a date with no schedule, and the
  domain events opening it recorded, all or nothing, provided the stored
  event still takes a poll: gauging interest, or picking a date with no
  poll open, and answers the poll as stored. Refused when it does not,
  which happens when another opening, a pick, a set date, a cancel or any other
  write that moved its status on committed since the caller read it:
  nothing is stored then (`:not_openable`).

  The poll stored is the event's current one from then on (`c:current/1`),
  the one with the last ID of the event's polls. One with an earlier ID
  than a poll stored already is refused too, nothing being stored
  (`:overtaken`): another opening took a later ID and committed since
  this one took its own, or the clock the IDs are made from is behind the
  one that made the last poll's. The caller decides again with a new ID.
  """
  @callback open(Event.t(), DatePoll.t(), [DatePollOpened.t()]) ::
              {:ok, DatePoll.t()} | {:error, :not_openable | :overtaken}

  @doc """
  The current poll of the event with the ID: the one opened last, open or
  closed, whatever the event's status since, with its ballots in the
  order their Persons first voted, those who voted at the same instant by
  PersonId.
  """
  @callback current(EventId.t()) :: {:ok, DatePoll.t()} | {:error, :not_found}

  @doc """
  The open poll of the event with the ID, one at most, as `current/1`
  answers it, or nil when it has none. It is the current poll but for what
  a server older than the check of the IDs in `c:open/3` stores while it
  serves beside this one, or stored before: an opening that waited while
  another poll was opened with a later ID, then closed, left its poll open
  behind that one. What must leave no poll open on the event reads this
  one.
  """
  @callback open_on(EventId.t()) :: DatePoll.t() | nil

  @doc """
  Stores `ballot` in `poll`, replacing whole the one its Person cast
  before, and the domain events the vote recorded, all or nothing,
  provided what the vote was decided on still holds when it is stored:
  the event picks a date, `poll` is open, the Person is on the event's
  roster, and the ballot stored is `previous`, nil for none. Refused
  (`:stale`) when it does not, which happens when a close, a pick, a set
  date, a cancel, a change of the Person's participation or another vote of
  theirs committed since the caller read them: nothing is stored then,
  and the caller decides the vote again from what is stored.
  """
  @callback cast(
              DatePoll.t(),
              Ballot.t(),
              previous :: Ballot.t() | nil,
              [AvailabilitySubmitted.t() | AvailabilityChanged.t(), ...]
            ) :: :ok | {:error, :stale}

  @typedoc """
  Where a read of the polls due to close or to bump stopped: the deadline
  and the ID of the last poll it read, as the store ordered them. Only the
  repository looks inside it; the caller hands it back to read on.
  """
  @type cursor :: term()

  @typedoc """
  A poll a read of the polls due to close or to bump read: the poll, or,
  for one stored as the domain no longer takes it (a rule tightened since it
  was written, or a row written past the repository), the ID of the event it
  was opened on and what mapping it raised.
  """
  @type read :: {:ok, DatePoll.t()} | {:error, String.t(), Exception.t()}

  @doc """
  The open polls whose deadline has passed at `now`, an instant in UTC,
  as `Server.EventPlanning.Domain.DatePoll.close_at_deadline/2` decides
  it, on the events still picking a date, at most `limit`, the deadline
  that passed first first, then by ID: from the first, or past `cursor`,
  where the caller's last read stopped, in that order, so a caller that
  leaves one open still reads on past it. Each is answered as read, a poll
  the domain no longer takes included, so that one never stops the caller
  reading on. Answers the cursor of the last poll read with them, nil when
  it read none.

  A poll left open on an event that no longer picks a date, as a server
  older than the close by a set date or a cancel leaves it, is none of
  them: what moved the event on ended that vote, not the deadline.
  """
  @callback due_to_close(DateTime.t(), cursor() | nil, pos_integer()) ::
              {[read()], cursor() | nil}

  @doc """
  Stores the close of `poll`, closed by the domain: its status and why it
  closed, whether its tally counts each of its ballots from then on, as
  its Person is on the event's roster or not when it is stored, and the
  domain events closing it recorded, all or nothing, provided the stored
  poll is still open and its event still picks a date. Refused
  (`:not_open`) when they are not, which happens when another close, a pick,
  a set date or a cancel committed since the caller read it: nothing is
  stored then, so a poll closes once, with one `DatePollClosed`.
  """
  @callback close(DatePoll.t(), [DatePollClosed.t(), ...]) :: :ok | {:error, :not_open}

  @doc """
  Stores the close of `poll` as `c:close/2` does, provided the ballots its
  tally counts from then on are exactly `counted`, the ones the caller
  decided from, in any order. Refused (`:changed_since_read`), nothing being
  stored, when they are not, which happens when a vote or a change of the
  event's roster committed since the caller read them, and when `c:close/2`
  refuses it: the caller decides again from what is stored.
  """
  @callback close_counting(DatePoll.t(), counted :: [Ballot.t()], [DatePollClosed.t(), ...]) ::
              :ok | {:error, :changed_since_read}

  @doc """
  The open polls a bump is due for at `now`, an instant in UTC, as
  `Server.EventPlanning.Domain.DatePoll.bump/2` decides it, on the events
  still picking a date, at most `limit`, the earliest deadline first, then
  by ID: from the first, or past `cursor`, as `due_to_close/3` reads, with
  the cursor of the last poll read.
  """
  @callback due_to_bump(DateTime.t(), cursor() | nil, pos_integer()) ::
              {[read()], cursor() | nil}

  @doc """
  Stores the bump of `poll`, as the domain bumped it: the bump instant it
  was bumped for, and the domain events bumping it recorded, all or
  nothing, provided the stored poll is still open, was not bumped for that
  instant or a later one, and its event still picks a date. Refused
  (`:not_due`) when not, which happens when another run, a close, a set
  date or a cancel committed since the caller read it: nothing is stored
  then, so a poll is bumped once for a bump instant, with one
  `DatePollBumpDue`.
  """
  @callback bump(DatePoll.t(), [DatePollBumpDue.t(), ...]) :: :ok | {:error, :not_due}
end
