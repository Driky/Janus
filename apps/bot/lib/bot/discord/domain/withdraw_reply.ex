defmodule Bot.Discord.Domain.WithdrawReply do
  @moduledoc """
  The private messages to a member who clicked Withdraw on the Overview
  tab of their personal event view (see `Bot.Discord.Domain.OverviewTab`)
  when the tab could not show them Withdrawn: why their withdrawal could
  not be recorded, or that it was and the tab could not be redrawn. Each
  is a message of its own beside the tab, which stays as it was, still
  true as of its last draw.
  """

  @doc """
  What a member is told, privately, when there is no event they may see:
  it was deleted, or they may not see it.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc """
  What a member is told, privately, when the event is a draft, which has
  no roster to withdraw from until it is published.
  """
  @spec not_published() :: String.t()
  def not_published, do: "This event is not published yet."

  @doc """
  What a member is told, privately, when the event no longer takes a
  withdrawal: it took place, is settling up, done or cancelled since the
  tab was drawn.
  """
  @spec no_longer_open() :: String.t()
  def no_longer_open,
    do: "This event took place or was cancelled: it takes no more withdrawals."

  @doc """
  What a member is told, privately, when they are not on the roster, so
  have nothing to withdraw from: they declined on the status card since
  the tab was drawn. Refresh shows where they stand.
  """
  @spec not_on_roster() :: String.t()
  def not_on_roster,
    do:
      "You are not on this event's roster, so there is nothing to withdraw from. Click Refresh to see where you stand."

  @doc """
  What a member is told, privately, when Janus could not withdraw them:
  the server could not be reached or failed, the acting Person could not
  be resolved, or the bot failed. The withdrawal may or may not have been
  recorded: one that timed out may have committed after all, and a crash
  may have come after the call reached the server. Clicking again is safe
  either way: the server records a withdrawal only when it changes the
  member's status, a participant already Withdrawn being answered the
  same with nothing recorded.
  """
  @spec not_confirmed() :: String.t()
  def not_confirmed,
    do: "Janus could not withdraw you from this event. Clicking Withdraw again is safe."

  @doc """
  What a member is told, privately, when the server refused to record
  their withdrawal in a way that does not pass with time: it refused the
  bot's API token, no longer knows the acting Person, or gave a reason
  this bot does not know, as a newer server may. Clicking again would be
  refused the same, so the reply sends the member to whoever runs the
  bot, whose log says why.
  """
  @spec not_recorded() :: String.t()
  def not_recorded,
    do: "Janus could not record that you withdrew. Ask whoever runs the bot to check its log."

  @doc """
  What a member is told, privately, when the server recorded their
  withdrawal but the tab could not be redrawn: their view could not be
  read again, or the tab could not be drawn. The tab stays as it was, now
  out of date, and Refresh reads the view again.
  """
  @spec withdrawn_tab_not_redrawn() :: String.t()
  def withdrawn_tab_not_redrawn,
    do:
      "You withdrew from this event, but this tab could not be redrawn. " <>
        "Click Refresh to see where you stand."
end
