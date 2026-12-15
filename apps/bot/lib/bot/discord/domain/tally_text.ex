defmodule Bot.Discord.Domain.TallyText do
  @moduledoc """
  How a date poll's tally is written wherever a message shows it, once, so
  that no two of them say it differently: the counts of a date option
  ("3 yes · 1 if needed"), and the mark of the one that leads, or of those
  that are tied.
  """

  alias Bot.Discord.Domain.DatePoll

  @doc """
  The tally of `option`: its yes, then its if needed, each left out at 0,
  or "nobody yet" when both are.
  """
  @spec counts(DatePoll.option()) :: String.t()
  def counts(%{yes_count: yes_count, if_needed_count: if_needed_count}) do
    case {yes_count, if_needed_count} do
      {0, 0} -> "nobody yet"
      {yes, 0} -> "#{yes} yes"
      {0, if_needed} -> "#{if_needed} if needed"
      {yes, if_needed} -> "#{yes} yes · #{if_needed} if needed"
    end
  end

  @doc """
  What follows the counts of the date option `option_id` when it is in
  `leader`, what leads its poll's tally: " · leads" for the clear leader,
  " · tied" for each option of a tie, and nothing for any other.
  """
  @spec mark(DatePoll.leader(), String.t()) :: String.t()
  def mark({:clear_leader, option_id}, option_id), do: " · leads"

  def mark({:tie, option_ids}, option_id),
    do: if(option_id in option_ids, do: " · tied", else: "")

  def mark(_leader, _option_id), do: ""
end
