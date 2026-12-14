defmodule Server.EventPlanning.Domain.DatePoll do
  @moduledoc """
  The date poll aggregate: the vote by which the participants on an
  event's roster say which date options suit them, so its organizers pick
  the date.

  A poll holds 2 to 25 date options, candidate starts, all distinct and
  still ahead when it is opened; several may fall on the same day. Its
  deadline, the instant it closes by itself, is ahead too, and before its
  earliest date option, so every option is still ahead when it closes
  (`openable/3`).
  """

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
end
