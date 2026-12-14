defmodule ServerWeb.Schemas.DatePollValues do
  @moduledoc """
  The values several of the date poll's schemas share, each written once
  here: how many date options a poll holds, and the ways a poll closes.
  """

  @min_options 2
  @max_options 25
  @closed_reasons ["deadline", "organizer", "pick", "set_date", "cancel"]

  @doc """
  The fewest date options a poll holds, so also the fewest answers of a
  ballot and the fewest date options of a tie.
  """
  @spec min_options() :: 2
  def min_options, do: @min_options

  @doc """
  The most date options a poll holds, the most options a Discord dropdown
  takes, so also the most answers of a ballot and date options of a tie.
  """
  @spec max_options() :: 25
  def max_options, do: @max_options

  @doc """
  The ways a poll closes, whichever comes first: its deadline, an
  organizer closing it early, a pick, a set date or the event's cancel.
  """
  @spec closed_reasons() :: [String.t()]
  def closed_reasons, do: @closed_reasons
end
