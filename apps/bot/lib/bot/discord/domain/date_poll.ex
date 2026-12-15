defmodule Bot.Discord.Domain.DatePoll do
  @moduledoc """
  An event's current date poll as the server gives it, as plain data: its
  ID, whether it is `open` or `closed`, its poll deadline as a UTC
  instant, the duration, in minutes, and the IANA time zone its date
  options share, its bump setting, whether it auto-accepts the clear
  leader at the deadline, and its date options, earliest start
  first, each with its ID, its start as a UTC instant and its tally: how
  many counted ballots answer yes and how many if needed. With them, what
  leads the tally, and the reader's own answers, nil for a reader acting
  for no Person and for one who has not voted, and the PersonIds of those
  who have voted, which no card shows: the bump
  (`Bot.Discord.Domain.PollBump`) reminds the others.

  The cards show it where they show an event's date, while the event
  picks a date and so has no schedule.
  """

  @enforce_keys [
    :date_poll_id,
    :status,
    :deadline_at,
    :duration_minutes,
    :time_zone,
    :bump_every_day,
    :options
  ]
  defstruct @enforce_keys ++
              [auto_accept: false, leader: :none, own_answers: nil, voter_ids: []]

  @typedoc """
  A date option: its ID, the instant the event would start, and its
  tally, how many counted ballots answer yes and how many if needed.
  """
  @type option :: %{
          required(:option_id) => String.t(),
          required(:starts_at) => DateTime.t(),
          required(:yes_count) => non_neg_integer(),
          required(:if_needed_count) => non_neg_integer()
        }

  @typedoc """
  What leads the tally: one date option ahead, by its ID, several equal on
  both counts, or none while nobody is available.
  """
  @type leader :: {:clear_leader, String.t()} | {:tie, [String.t(), ...]} | :none

  @typedoc "One answer of a ballot: yes, if needed (given in the web grid only) or no."
  @type answer :: :yes | :if_needed | :no

  @typedoc """
  A date poll as its organizer states it, to open it: the starts of its
  date options, each on the wall clock of `time_zone` to the minute
  (`YYYY-MM-DDTHH:MM`), in the order stated, the duration and the IANA
  time zone they share, its deadline on the same wall clock, its bump
  setting and whether its clear leader is auto-accepted.
  """
  @type stated :: %{
          options: [String.t()],
          duration_minutes: integer(),
          time_zone: String.t(),
          deadline_at_local: String.t(),
          bump_every_day: boolean(),
          auto_accept: boolean()
        }

  @type t :: %__MODULE__{
          date_poll_id: String.t(),
          status: String.t(),
          deadline_at: DateTime.t(),
          duration_minutes: pos_integer(),
          time_zone: String.t(),
          bump_every_day: boolean(),
          auto_accept: boolean(),
          options: [option(), ...],
          leader: leader(),
          own_answers: %{String.t() => answer()} | nil,
          voter_ids: [String.t()]
        }

  @doc "Whether `poll` takes votes: it is open."
  @spec open?(t()) :: boolean()
  def open?(%__MODULE__{status: status}), do: status == "open"

  @doc """
  The date options of `poll` that can still be picked at `now`, the current
  instant: those whose start has not passed. The server's rule: a start
  before the current instant has passed, one at it has not.
  """
  @spec still_ahead(t(), DateTime.t()) :: [option()]
  def still_ahead(%__MODULE__{options: options}, %DateTime{} = now),
    do: Enum.reject(options, &DateTime.before?(&1.starts_at, now))
end
