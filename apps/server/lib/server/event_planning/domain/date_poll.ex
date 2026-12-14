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
  every day of the poll rather than on the last 3 only.

  It is open from the moment it is opened (`open/2`) until it is closed,
  once and for good; why it closed and the date option chosen, if any,
  come with the stories that close it and pick from it. Its options,
  deadline and settings are never changed.
  """

  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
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
  defstruct @enforce_keys ++ [closed_reason: nil, chosen_option_id: nil]

  @typedoc """
  Why a poll closed, whichever came first: its deadline, an organizer
  closing it early, a pick, a set date or the event's cancel.
  """
  @type closed_reason :: :deadline | :organizer | :pick | :set_date | :cancel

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
          chosen_option_id: DateOptionId.t() | nil,
          options: [DateOption.t(), ...]
        }

  @typedoc """
  A poll as its organizer opens it: its ID, the event it is opened on, its
  date options in the order stated, the duration and the time zone they
  share, its deadline and its bump setting.
  """
  @type opening :: %{
          id: DatePollId.t(),
          event_id: EventId.t(),
          options: [DateOption.t()],
          duration: EventDuration.t(),
          time_zone: TimeZone.t(),
          deadline_at: DateTime.t(),
          bump_every_day: boolean()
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
        },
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
         options: Enum.sort_by(options, & &1.starts_at, DateTime)
       }}
    end
  end

  @doc "Whether `poll` is open: votes are taken until it is closed."
  @spec open?(t()) :: boolean()
  def open?(%__MODULE__{status: status}), do: status == :open
end
