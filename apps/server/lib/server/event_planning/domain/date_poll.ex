defmodule Server.EventPlanning.Domain.DatePoll do
  @moduledoc """
  The date poll aggregate: the vote by which the participants on an
  event's roster say which date options suit them, so its organizers pick
  the date.

  A poll holds 2 to 25 date options, candidate starts, all distinct and
  still ahead when it is opened; several may fall on the same day. Its
  deadline, the instant it closes by itself, is ahead too, and before its
  earliest date option, so every option is still ahead when it closes
  (`openable/3`). Its date options share one duration and one time zone,
  the poll's, and it keeps its bump setting, whether a bump is posted on
  every day of the poll rather than on the last 3 only, and whether its
  clear leader is chosen at its deadline (`auto_accept`).

  It is open from the moment it is opened (`open/2`) until it is closed,
  once and for good, keeping why: by its deadline (`close_at_deadline/2`),
  by an organizer before it (`close_early/4`), or by a pick, a set date or
  the event's cancel (`close_with_event/2`). Closing it chooses no date
  option: a pick chooses one (`choose/3`), whether it closes the poll or the
  poll was closed already, and so does auto-accept at the deadline, when the
  poll has it on (`choose_clear_leader/3`).
  Its options, deadline and settings are never changed.

  While it is open, it is bumped (`bump/2`) at whole days before its
  deadline, by its bump setting, once for each such instant, for the
  participants who have not voted yet.

  While it is open, a participant on the event's roster votes (`vote/5`):
  the poll holds one ballot per Person, in the order they first voted,
  replaced whole by each vote. Its tally (`tally/2`) counts the ballots of
  the participants on the roster, and ranks each date option by how many
  are available for it (yes or if needed), then by how many answered
  yes ([ADR 0065](docs/adr/0065-the-tally-counts-the-roster-available-first.md)).
  Closing the poll freezes which ballots are counted, and the tally with
  them: those of the participants on the roster when it closed
  (`counted_at_close`), whatever the roster becomes afterwards.
  """

  alias Server.EventPlanning.Domain.AvailabilityChanged
  alias Server.EventPlanning.Domain.AvailabilitySubmitted
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePollBumpDue
  alias Server.EventPlanning.Domain.DatePollClosed
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone

  @enforce_keys [
    :id,
    :event_id,
    :status,
    :opened_at,
    :deadline_at,
    :duration,
    :time_zone,
    :bump_every_day,
    :options
  ]
  defstruct @enforce_keys ++
              [
                auto_accept: false,
                closed_reason: nil,
                chosen_option_id: nil,
                ballots: [],
                counted_at_close: nil,
                last_bump_at: nil
              ]

  @typedoc """
  Why a poll closed, whichever came first: its deadline, an organizer
  closing it early, a pick, a set date or the event's cancel.
  """
  @type closed_reason :: :deadline | :organizer | :pick | :set_date | :cancel

  @typedoc """
  A poll. `counted_at_close` holds the PersonIds of the voters whose
  ballots were counted when it closed, or nil until a close is stored: the
  store takes them from the roster under the event's lock, so no change to
  the roster slips between them and the close
  (`c:Server.EventPlanning.Domain.DatePollRepository.close/2`).
  `last_bump_at` is the last bump instant a `DatePollBumpDue` was recorded
  for, or nil while none was: the instant the bump was due, not the one it
  was recorded at.
  """
  @type t :: %__MODULE__{
          id: DatePollId.t(),
          event_id: EventId.t(),
          status: :open | :closed,
          closed_reason: closed_reason() | nil,
          opened_at: DateTime.t(),
          deadline_at: DateTime.t(),
          duration: EventDuration.t(),
          time_zone: TimeZone.t(),
          bump_every_day: boolean(),
          auto_accept: boolean(),
          chosen_option_id: DateOptionId.t() | nil,
          options: [DateOption.t(), ...],
          ballots: [Ballot.t()],
          counted_at_close: [PersonId.t()] | nil,
          last_bump_at: DateTime.t() | nil
        }

  @typedoc """
  A poll as its organizer opens it: its ID, the event it is opened on, its
  date options in the order stated, the duration and the time zone they
  share, its deadline, its bump setting and whether its clear leader is
  auto-accepted, false when left out.
  """
  @type opening :: %{
          required(:id) => DatePollId.t(),
          required(:event_id) => EventId.t(),
          required(:options) => [DateOption.t()],
          required(:duration) => EventDuration.t(),
          required(:time_zone) => TimeZone.t(),
          required(:deadline_at) => DateTime.t(),
          required(:bump_every_day) => boolean(),
          optional(:auto_accept) => boolean()
        }

  @min_options 2
  @max_options 25

  @typedoc """
  What breaks a rule of a poll being opened: its date options as a whole,
  the date option at an index in the order its organizer stated them, from
  0, or its deadline.
  """
  @type broken :: :options | {:option, non_neg_integer()} | :deadline

  @doc """
  Whether a poll can be opened at `now`, the current instant, with the
  date options starting at `starts`, in the order their organizer states
  them, and closing by itself at `deadline_at`. Refused, naming what
  breaks the rule and why, in this order: fewer than 2 or more than 25
  date options; the first date option that is before `now` or repeats an
  earlier one, compared as instants; a deadline before `now`; a deadline
  that is not before the earliest date option. An instant at `now` has
  not passed, as an event's start at it has not.
  """
  @spec openable([DateTime.t()], DateTime.t(), DateTime.t()) ::
          :ok | {:error, {broken(), String.t()}}
  def openable(starts, %DateTime{} = deadline_at, %DateTime{} = now) when is_list(starts) do
    with :ok <- counted(starts),
         :ok <- ahead_and_distinct(starts, now) do
      deadline(deadline_at, earliest(starts), now)
    end
  end

  defp counted(starts) do
    if length(starts) in @min_options..@max_options,
      do: :ok,
      else:
        {:error,
         {:options, "a date poll has from #{@min_options} to #{@max_options} date options"}}
  end

  # Each date option against the current instant and those stated before
  # it: the first that breaks a rule is the one named.
  defp ahead_and_distinct(starts, now) do
    starts
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {start, index}, {:ok, earlier} ->
      cond do
        DateTime.before?(start, now) ->
          {:halt, {:error, {{:option, index}, "the date option is in the past"}}}

        Enum.any?(earlier, &(DateTime.compare(&1, start) == :eq)) ->
          {:halt, {:error, {{:option, index}, "the date option repeats an earlier one"}}}

        true ->
          {:cont, {:ok, [start | earlier]}}
      end
    end)
    |> case do
      {:ok, _starts} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp deadline(deadline_at, earliest, now) do
    cond do
      DateTime.before?(deadline_at, now) ->
        {:error, {:deadline, "the deadline is in the past"}}

      not DateTime.before?(deadline_at, earliest) ->
        {:error, {:deadline, "the deadline is before the earliest date option"}}

      true ->
        :ok
    end
  end

  defp earliest(starts), do: Enum.min(starts, DateTime)

  @doc """
  Opens the poll `opening` describes at `now`, the current instant, kept
  in whole seconds as the instant it was opened: open, with its date
  options earliest start first. What `openable/3` refuses is
  refused, naming the date option by its index in the order stated.
  """
  @spec open(opening(), DateTime.t()) :: {:ok, t()} | {:error, {broken(), String.t()}}
  def open(
        %{
          id: %DatePollId{} = id,
          event_id: %EventId{} = event_id,
          options: options,
          duration: %EventDuration{} = duration,
          time_zone: %TimeZone{} = time_zone,
          deadline_at: %DateTime{} = deadline_at,
          bump_every_day: bump_every_day
        } = opening,
        %DateTime{} = now
      )
      when is_boolean(bump_every_day) do
    with :ok <- openable(Enum.map(options, & &1.starts_at), deadline_at, now) do
      {:ok,
       %__MODULE__{
         id: id,
         event_id: event_id,
         status: :open,
         opened_at: DateTime.truncate(now, :second),
         deadline_at: deadline_at,
         duration: duration,
         time_zone: time_zone,
         bump_every_day: bump_every_day,
         auto_accept: Map.get(opening, :auto_accept, false),
         options: Enum.sort_by(options, & &1.starts_at, DateTime)
       }}
    end
  end

  @doc "Whether `poll` is open: votes are taken until it is closed."
  @spec open?(t()) :: boolean()
  def open?(%__MODULE__{status: status}), do: status == :open

  @doc """
  Closes `poll` by its deadline, which has passed at `now`, the current
  instant, and the `DatePollClosed` it records, reason `:deadline`. No
  date is chosen here: the event stays picking a date and waits for its
  organizers, unless its clear leader is auto-accepted
  (`Server.EventPlanning.Domain.Event.auto_accept/4`). Refused, recording nothing: a poll closed already, by
  whatever closed it first (`:not_open`), and one whose deadline has not
  passed (`:deadline_not_passed`), a deadline at `now` included.
  """
  @spec close_at_deadline(t(), DateTime.t()) ::
          {:ok, t(), [DatePollClosed.t(), ...]} | {:error, :not_open | :deadline_not_passed}
  def close_at_deadline(
        %__MODULE__{status: :open, deadline_at: deadline_at} = poll,
        %DateTime{} = now
      ) do
    if DateTime.before?(deadline_at, now),
      do: closed(poll, :deadline),
      else: {:error, :deadline_not_passed}
  end

  def close_at_deadline(%__MODULE__{status: :closed}, %DateTime{}), do: {:error, :not_open}

  # A poll's bump instants are whole days before its deadline, a day being
  # 24 elapsed hours, whatever the clocks of its time zone do. By default
  # it is bumped at the last 3 only. A missed one may be recorded late, by
  # at most the grace.
  @day_s 24 * 60 * 60
  @last_days 3
  @bump_grace_s 60 * 60

  @doc """
  The time between two bump instants of a poll, and the least between its
  opening and its first, in seconds, for the repository's read of the polls
  due.
  """
  @spec bump_day_s() :: 86_400
  def bump_day_s, do: @day_s

  @doc """
  How many bump instants before its deadline a poll is bumped at by
  default, for the repository's read of the polls due.
  """
  @spec last_bump_days() :: 3
  def last_bump_days, do: @last_days

  @doc """
  How long after a bump instant a missed bump may still be recorded, in
  seconds, for the repository's read of the polls due.
  """
  @spec bump_grace_s() :: 3600
  def bump_grace_s, do: @bump_grace_s

  @doc """
  Bumps `poll` at `now`, the current instant: the poll with the bump
  instant it is bumped for, and the `DatePollBumpDue` it records.

  Its bump instants are whole days before its deadline (24 hours before,
  48 hours before, and so on), never less than 24 hours after it opened:
  the last 3 only by default, all of them with Bump every day. A poll is
  bumped once for each, at that instant or up to an hour after it, as when
  the server was down: one missed by more is skipped, so two bumps of a
  poll are recorded at least 23 hours apart.

  Refused, recording nothing: a closed poll (`:not_open`), and one with no
  bump due at `now` (`:no_bump_due`), its last one bumped already included.
  """
  @spec bump(t(), DateTime.t()) ::
          {:ok, t(), [DatePollBumpDue.t(), ...]} | {:error, :not_open | :no_bump_due}
  def bump(%__MODULE__{status: :closed}, %DateTime{}), do: {:error, :not_open}

  def bump(%__MODULE__{status: :open} = poll, %DateTime{} = now) do
    days_left = days_left(poll, now)
    bump_at = DateTime.add(poll.deadline_at, -days_left * @day_s, :second)

    if days_left >= 1 and (days_left <= @last_days or poll.bump_every_day) and
         within_grace?(bump_at, now) and a_day_after_opening?(poll, bump_at) and
         not bumped_for?(poll, bump_at),
       do:
         {:ok, %{poll | last_bump_at: bump_at},
          [%DatePollBumpDue{event_id: poll.event_id, date_poll_id: poll.id}]},
       else: {:error, :no_bump_due}
  end

  # How many days before the deadline the latest bump instant at or before
  # `now` is: the days left, a started one counting whole; 0 or less once
  # the deadline came.
  defp days_left(%__MODULE__{deadline_at: deadline_at}, now) do
    left = DateTime.diff(deadline_at, now, :microsecond)
    -Integer.floor_div(-left, @day_s * 1_000_000)
  end

  defp within_grace?(bump_at, now),
    do: not DateTime.after?(now, DateTime.add(bump_at, @bump_grace_s, :second))

  defp a_day_after_opening?(%__MODULE__{opened_at: opened_at}, bump_at),
    do: not DateTime.before?(bump_at, DateTime.add(opened_at, @day_s, :second))

  defp bumped_for?(%__MODULE__{last_bump_at: nil}, _bump_at), do: false

  defp bumped_for?(%__MODULE__{last_bump_at: last_bump_at}, bump_at),
    do: not DateTime.before?(last_bump_at, bump_at)

  @typedoc "Why an early close was refused, nothing being recorded."
  @type close_early_error :: :not_an_organizer | :not_published | :no_poll | :poll_changed

  @doc """
  Closes `poll`, the current poll of `event`, nil while none was ever
  opened on it, for `acting_person_id`, before its deadline, and the
  `DatePollClosed` it records, reason `:organizer`. `date_poll_id` is the ID
  of the poll they mean to close, as sent. No date is chosen: the event
  stays picking a date and waits for its organizers.

  Refused, recording nothing, in this order: a Person who is not one of
  the event's organizers (`:not_an_organizer`), whatever their role in its
  Discord server; a draft (`:not_published`); an event on which no poll was
  ever opened (`:no_poll`); and a poll that is not the event's current one
  (`:poll_changed`), such as one replaced since the organizer saw it: a
  poll closes for good, so the one they did not mean stays open. A poll
  closed already, by whatever closed it first, is answered as it is, with
  nothing recorded, so a retried click is harmless. So is the poll of an
  event that no longer picks a date, even one still stored open, as a
  server older than `close_with_event/2` leaves it: what moved the event
  on, a set date or a cancel, ended that vote, not the organizer.
  """
  @spec close_early(Event.t(), t() | nil, String.t(), PersonId.t()) ::
          {:ok, t(), [DatePollClosed.t()]} | {:error, close_early_error()}
  def close_early(%Event{} = event, poll, date_poll_id, %PersonId{} = acting_person_id) do
    cond do
      not Event.organizer?(event, acting_person_id) -> {:error, :not_an_organizer}
      event.status == :draft -> {:error, :not_published}
      is_nil(poll) -> {:error, :no_poll}
      poll.id.value != date_poll_id -> {:error, :poll_changed}
      event.status == :picking_a_date and open?(poll) -> closed(poll, :organizer)
      true -> {:ok, poll, []}
    end
  end

  @doc """
  Closes `poll`, the open poll of an event, nil when it has none, because
  an organizer picked the event's date (`:pick`) or set it directly
  (`:set_date`), or the event was cancelled (`:cancel`), and the
  `DatePollClosed` it records, with that reason. No date option is chosen,
  even when the date set is one of them: the one picked is `choose/3`'s.
  The caller records it before the domain event of what closed the poll, in
  the same transaction, so no poll stays open on an event that is scheduled
  or cancelled. Given no poll, it closes nothing and records nothing.
  """
  @spec close_with_event(t() | nil, :pick | :set_date | :cancel) ::
          {t(), [DatePollClosed.t(), ...]} | {nil, []}
  def close_with_event(%__MODULE__{status: :open} = poll, reason)
      when reason in [:pick, :set_date, :cancel] do
    {:ok, closed, recorded} = closed(poll, reason)
    {closed, recorded}
  end

  def close_with_event(nil, _reason), do: {nil, []}

  @typedoc """
  Why a date option was not chosen: it is not one of the poll's, naming the
  field of the pick at fault, or its start has passed.
  """
  @type choose_error :: {:invalid, [:option_id, ...], String.t()} | :option_passed

  @doc """
  Chooses the date option of `poll` with the ID `option_id`, as sent, at
  `now`, the current instant: any of them, whatever the tally and whether or
  not anyone voted, while the poll is open or once it is closed. Answers the
  poll keeping that choice and the schedule it makes, the date option's
  start with the poll's duration and time zone. Refused: an ID that is none
  of the poll's date options', such as one of a poll that this one replaced,
  then a date option whose start has passed (`:option_passed`), as a set
  date in the past is, a start at `now` not having passed. Whether the event
  takes a date is `Server.EventPlanning.Domain.Event.pick_date/5`'s to check.
  """
  @spec choose(t(), String.t(), DateTime.t()) ::
          {:ok, t(), Schedule.t()} | {:error, choose_error()}
  def choose(%__MODULE__{options: options} = poll, option_id, %DateTime{} = now)
      when is_binary(option_id) do
    with %DateOption{} = option <- Enum.find(options, &(&1.id.value == option_id)),
         schedule = %Schedule{
           starts_at: option.starts_at,
           time_zone: poll.time_zone,
           duration: poll.duration
         },
         false <- Schedule.start_passed?(schedule, now) do
      {:ok, %{poll | chosen_option_id: option.id}, schedule}
    else
      nil ->
        {:error, {:invalid, [:option_id], "the date option is not one of the current poll's"}}

      true ->
        {:error, :option_passed}
    end
  end

  @doc """
  Chooses the clear leader of `poll` at `now`, the current instant, when
  its organizer chose auto-accept as they opened it: the one date option
  ahead in the tally that counts the ballots of `roster`, the PersonIds of
  the participants on the event's roster (`tally/2`). Answers as `choose/3`
  does, or `:none`, the date being the organizers' to pick: with
  auto-accept off, on a tie, with nobody available for any date option, and
  when the leader's start has passed. The deadline comes before every date
  option, so that last one takes a poll closed late, the server having been
  down past the start.
  """
  @spec choose_clear_leader(t(), [PersonId.t()], DateTime.t()) ::
          {:ok, t(), Schedule.t()} | :none
  def choose_clear_leader(%__MODULE__{auto_accept: false}, roster, %DateTime{})
      when is_list(roster),
      do: :none

  def choose_clear_leader(%__MODULE__{auto_accept: true} = poll, roster, %DateTime{} = now)
      when is_list(roster) do
    with {:clear_leader, option_id} <- tally(poll, roster).leader,
         {:ok, chosen, schedule} <- choose(poll, option_id.value, now) do
      {:ok, chosen, schedule}
    else
      _tie_or_none_or_passed -> :none
    end
  end

  defp closed(%__MODULE__{} = poll, reason) do
    {:ok, %{poll | status: :closed, closed_reason: reason},
     [%DatePollClosed{event_id: poll.event_id, date_poll_id: poll.id, reason: reason}]}
  end

  @typedoc """
  One answer of a ballot as the voter states it: the ID of the date
  option it answers, as sent, and the answer.
  """
  @type stated_answer :: %{option_id: String.t(), answer: Ballot.answer()}

  @typedoc """
  A ballot that is not one answer for every date option of the poll, each
  exactly once: the field at fault, an answer by its index in the order
  stated, from 0, or the answers as a whole, and why.
  """
  @type invalid_ballot ::
          {:invalid, [:answers | non_neg_integer() | :option_id, ...], String.t()}

  @typedoc "Why a vote was refused, nothing being recorded."
  @type vote_error ::
          :not_published
          | :no_longer_open
          | :no_poll
          | :poll_closed
          | :not_on_roster
          | invalid_ballot()

  @doc """
  The ballot `person_id` casts in `poll`, the current poll of `event`,
  nil while none was ever opened on it, given their participation in the
  event, nil while they have none, and `answers`, one per date option of
  the poll in any order, with the domain events it records:
  `AvailabilitySubmitted` for their first ballot in the poll,
  `AvailabilityChanged` for one that differs from the ballot they cast
  before, which it replaces whole, and nothing for the same answers
  again, the ballot they cast before being answered.

  Refused, recording nothing, in this order: a draft (`:not_published`);
  an event that took place, is settling up, done or cancelled
  (`:no_longer_open`); no poll ever opened (`:no_poll`); a poll closed,
  or the poll of an event no longer picking a date (`:poll_closed`); a
  Person not on the roster, with no participation, Declined or Withdrawn
  (`:not_on_roster`); then a ballot that is not one answer for every date
  option of the poll, each exactly once: the first answer whose date
  option is not the poll's or was answered before, by its index, then a
  date option left out. Whether the Person may see the event is the use
  case's to check.
  """
  @spec vote(Event.t(), t() | nil, Participation.t() | nil, PersonId.t(), [stated_answer()]) ::
          {:ok, Ballot.t(), [AvailabilitySubmitted.t() | AvailabilityChanged.t()]}
          | {:error, vote_error()}
  def vote(%Event{} = event, poll, participation, %PersonId{} = person_id, answers)
      when is_list(answers) do
    with :ok <- takes_votes(event, poll),
         :ok <- on_roster(participation),
         {:ok, ballot} <- ballot(poll, person_id, answers),
         do: {:ok, ballot, recorded(event, poll, ballot)}
  end

  defp takes_votes(%Event{status: :draft}, _poll), do: {:error, :not_published}

  defp takes_votes(%Event{status: status}, _poll)
       when status in [:took_place, :settling_up, :done, :cancelled],
       do: {:error, :no_longer_open}

  defp takes_votes(%Event{}, nil), do: {:error, :no_poll}

  # A poll is open only while its event picks a date: once a date is set
  # or picked, the event is scheduled and the poll takes no vote, whatever
  # it says.
  defp takes_votes(%Event{status: :picking_a_date}, %__MODULE__{status: :open}), do: :ok
  defp takes_votes(%Event{}, %__MODULE__{}), do: {:error, :poll_closed}

  defp on_roster(%Participation{} = participation) do
    if Participation.on_roster?(participation), do: :ok, else: {:error, :not_on_roster}
  end

  defp on_roster(nil), do: {:error, :not_on_roster}

  # Each answer against the poll's date options and those answered before
  # it: the first that breaks a rule is named; then every date option of
  # the poll must be answered.
  defp ballot(%__MODULE__{options: options}, person_id, answers) do
    option_ids = Enum.map(options, & &1.id)

    answers
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, %{}}, fn {answer, index}, {:ok, given} ->
      case answered(answer, index, option_ids, given) do
        {:ok, option_id, answer} -> {:cont, {:ok, Map.put(given, option_id, answer)}}
        {:error, invalid} -> {:halt, {:error, invalid}}
      end
    end)
    |> whole(person_id, option_ids)
  end

  defp answered(%{option_id: id, answer: answer}, index, option_ids, given) do
    case DateOptionId.new(id) do
      {:ok, option_id} ->
        cond do
          option_id not in option_ids ->
            invalid_answer(index, "the date option is not one of the poll's")

          Map.has_key?(given, option_id) ->
            invalid_answer(index, "the date option is answered twice")

          true ->
            {:ok, option_id, answer}
        end

      {:error, _invalid} ->
        invalid_answer(index, "the date option is not one of the poll's")
    end
  end

  defp whole({:ok, given}, person_id, option_ids) when map_size(given) == length(option_ids),
    do:
      {:ok,
       %Ballot{person_id: person_id, answers: Enum.map(option_ids, &{&1, Map.fetch!(given, &1)})}}

  defp whole({:ok, _given}, _person_id, _option_ids),
    do: {:error, {:invalid, [:answers], "the ballot leaves out a date option of the poll"}}

  defp whole({:error, invalid}, _person_id, _option_ids), do: {:error, invalid}

  defp invalid_answer(index, message),
    do: {:error, {:invalid, [:answers, index, :option_id], message}}

  defp recorded(event, poll, %Ballot{person_id: person_id} = ballot) do
    case own_ballot(poll, person_id) do
      nil ->
        [%AvailabilitySubmitted{event_id: event.id, date_poll_id: poll.id, person_id: person_id}]

      ^ballot ->
        []

      _different ->
        [%AvailabilityChanged{event_id: event.id, date_poll_id: poll.id, person_id: person_id}]
    end
  end

  @doc "The ballot `person_id` cast in `poll`, or nil while they have not voted in it."
  @spec own_ballot(t(), PersonId.t() | nil) :: Ballot.t() | nil
  def own_ballot(%__MODULE__{}, nil), do: nil

  def own_ballot(%__MODULE__{ballots: ballots}, %PersonId{} = person_id),
    do: Enum.find(ballots, &(&1.person_id == person_id))

  @doc """
  Whether the tally of `poll` counts `ballot`, one of its ballots: while
  the poll is open, when its Person is on the roster, `roster` being the
  PersonIds of the participants on it. One who declined or withdrew keeps
  their ballot, uncounted, and it counts again once they come back. Once
  the poll is closed, when its Person was on the roster as it closed,
  whatever `roster` is.
  """
  @spec counted?(t(), Ballot.t(), [PersonId.t()]) :: boolean()
  def counted?(%__MODULE__{counted_at_close: nil}, %Ballot{person_id: person_id}, roster)
      when is_list(roster),
      do: person_id in roster

  def counted?(%__MODULE__{counted_at_close: counted}, %Ballot{person_id: person_id}, roster)
      when is_list(roster),
      do: person_id in counted

  @typedoc """
  What leads a tally: one date option ahead (`:clear_leader`), several
  equal on both counts (`:tie`, in the order of the poll's options), or
  none while nobody is available.
  """
  @type leader :: {:clear_leader, DateOptionId.t()} | {:tie, [DateOptionId.t(), ...]} | :none

  @typedoc """
  A poll's tally: per date option, in the order of the poll's options,
  how many counted ballots answer yes and how many if needed, and what
  leads.
  """
  @type tally :: %{
          options: [
            %{option_id: DateOptionId.t(), yes: non_neg_integer(), if_needed: non_neg_integer()}
          ],
          leader: leader()
        }

  @doc """
  The tally of `poll`, counting the ballots of `roster`, the PersonIds of
  the participants on the event's roster, or, once it is closed, the
  ballots counted when it closed (`counted?/3`). A date option's
  rank is how many participants are available for it (yes or if needed),
  then how many answered yes: one option ahead on both is the clear
  leader, options equal on both are a tie, and there is no leader while
  no option has anyone available, a poll with no ballot included.
  """
  @spec tally(t(), [PersonId.t()]) :: tally()
  def tally(%__MODULE__{options: options, ballots: ballots} = poll, roster)
      when is_list(roster) do
    counted = Enum.filter(ballots, &counted?(poll, &1, roster))

    counts =
      for %DateOption{id: option_id} <- options do
        answers = Enum.map(counted, &Ballot.answer(&1, option_id))

        %{
          option_id: option_id,
          yes: Enum.count(answers, &(&1 == :yes)),
          if_needed: Enum.count(answers, &(&1 == :if_needed))
        }
      end

    %{options: counts, leader: leader(counts)}
  end

  defp leader(counts) do
    case counts |> Enum.map(&rank/1) |> Enum.max() do
      {0, 0} -> :none
      best -> leading(for count <- counts, rank(count) == best, do: count.option_id)
    end
  end

  defp leading([option_id]), do: {:clear_leader, option_id}
  defp leading(tied), do: {:tie, tied}

  defp rank(%{yes: yes, if_needed: if_needed}), do: {yes + if_needed, yes}
end
