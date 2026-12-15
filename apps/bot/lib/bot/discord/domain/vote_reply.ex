defmodule Bot.Discord.Domain.VoteReply do
  @moduledoc """
  The private messages to a member who submitted the Dates tab's dropdown
  (see `Bot.Discord.Domain.DatesTab`) when the tab could not be redrawn
  with their new answers: why their vote was not taken, or that it was
  and the tab could not be redrawn. Each is a message of its own beside
  the tab, which stays as it was drawn.
  """

  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

  @doc """
  What a member is told when there is no event they may see: it was
  deleted, or they may not see it.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc "What a member is told when the event is a draft, which takes no vote."
  @spec not_published() :: String.t()
  def not_published, do: "This event is not published yet: its date poll takes no vote."

  @doc """
  What a member is told when the event took place, is settling up, done
  or cancelled since the tab was drawn.
  """
  @spec no_longer_open() :: String.t()
  def no_longer_open,
    do:
      "This event took place or was cancelled: its date poll takes no vote. Nothing was recorded."

  @doc "What a member is told when no date poll was ever opened on the event."
  @spec no_poll() :: String.t()
  def no_poll, do: "No date poll was opened for this event. Nothing was recorded."

  @doc """
  What a member is told when the poll closed since the tab was drawn:
  that the organizers pick the date, while the event still picks one
  (`nil`), or the date that was set, `schedule`, in the event's zone and
  in theirs, once it is scheduled. `:unknown`, the event's state not
  read, sends them to the Overview tab.
  """
  @spec poll_closed(EventSchedule.t() | nil | :unknown) :: String.t()
  def poll_closed(nil = _no_date_yet),
    do: "The date poll closed, so your vote was not recorded. The organizers pick the date."

  def poll_closed(:unknown),
    do:
      "The date poll closed, so your vote was not recorded. The Overview tab shows where " <>
        "the event stands."

  def poll_closed(%EventSchedule{} = schedule),
    do:
      "The date poll closed, so your vote was not recorded. The date is set: " <>
        "#{EventTime.local_span(schedule)}, which in your time zone is " <>
        "#{EventTime.start_for_viewer(schedule)}."

  @doc """
  What a member is told when they are not on the event's roster: with no
  participation, Declined or Withdrawn, an organizer included. Only a
  participant on the roster votes.
  """
  @spec not_on_roster() :: String.t()
  def not_on_roster,
    do:
      "Only participants on the roster vote: click Interested on the event's status card " <>
        "first, then vote again. Nothing was recorded."

  @doc """
  What a member is told when the dropdown was drawn for a poll replaced
  since: its date options are not the current poll's.
  """
  @spec poll_changed() :: String.t()
  def poll_changed,
    do:
      "The date poll changed since this tab was drawn, so your vote was not recorded. " <>
        "Open the Dates tab again to vote on the new one."

  @doc """
  What a member is told when Janus could not vote for them: the server
  could not be reached or failed, the acting Person could not be
  resolved, or the bot failed. The vote may or may not have been
  recorded, so the reply says to submit it again, which is safe: the
  same answers again record nothing.
  """
  @spec not_confirmed() :: String.t()
  def not_confirmed,
    do:
      "Janus could not confirm your vote. Pick your dates again and close the list: " <>
        "voting again is safe."

  @doc """
  What a member is told when the server refused the vote in a way that
  does not pass with time: it refused the bot's API token, no longer
  knows the acting Person, or gave a reason this bot does not know.
  """
  @spec not_recorded() :: String.t()
  def not_recorded,
    do: "Janus could not record your vote. Ask whoever runs the bot to check its log."

  @doc """
  What a member is told when the server took their vote but the tab could
  not be redrawn with it.
  """
  @spec voted_tab_not_redrawn() :: String.t()
  def voted_tab_not_redrawn,
    do: "Your vote is recorded, but this tab could not be redrawn. Click Refresh to see it."
end
