defmodule Server.EventPlanning.Domain.DatePoll do
  @moduledoc """
  The date poll aggregate: the vote by which the participants on an
  event's roster say which date options suit them, so its organizers pick
  the date.
  """

  @doc """
  Whether a poll can be opened at `now`, the current instant, with the
  date options starting at `starts`, in the order their organizer states
  them, and closing by itself at `deadline_at`.
  """
  @spec openable([DateTime.t()], DateTime.t(), DateTime.t()) :: :ok
  def openable(starts, %DateTime{} = _deadline_at, %DateTime{} = _now) when is_list(starts),
    do: :ok
end
