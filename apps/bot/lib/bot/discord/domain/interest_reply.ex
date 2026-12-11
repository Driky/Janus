defmodule Bot.Discord.Domain.InterestReply do
  @moduledoc """
  The private reply to a member who clicked Interested on a status card
  (see `Bot.Discord.Domain.StatusCard`): that they are on the event's
  roster, or why their interest could not be recorded or confirmed.
  """

  @doc """
  What a member whose interest the server recorded is told, privately:
  newly on the roster, Interested again after being Going, or Interested
  already, which the server does not tell apart, and which the reply is
  true of alike.
  """
  @spec interested() :: String.t()
  def interested, do: "You are Interested in this event, and on its roster."

  @doc """
  What a member is told, privately, when there is no event they may see:
  it was deleted, or they may not see it.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc """
  What a member is told, privately, when the event is a draft, which is
  its organizers' alone and has never taken interest.
  """
  @spec not_published() :: String.t()
  def not_published, do: "This event is not published yet."

  @doc """
  What a member is told, privately, when the event no longer takes
  interest: it took place, is settling up, done or cancelled.
  """
  @spec no_longer_takes_interest() :: String.t()
  def no_longer_takes_interest, do: "This event no longer takes interest."

  @doc """
  What a member is told, privately, when Janus could not confirm their
  interest: the server could not be reached or failed, the acting Person
  could not be resolved, or the bot failed. The interest may or may not
  have been recorded: a declaration that timed out may have committed
  after all, and a crash may have come after the call reached the server.
  Clicking again is safe either way: the click is the member's latest
  answer, and the server records it only when it changes their status, a
  Person already Interested being answered the same with nothing
  recorded.
  """
  @spec not_confirmed() :: String.t()
  def not_confirmed,
    do: "Janus could not confirm your interest. Clicking Interested again is safe."

  @doc """
  What a member is told, privately, when the server refused to record
  their interest in a way that does not pass with time: it refused the
  bot's API token, no longer knows the acting Person, or gave a reason
  this bot does not know, as a newer server may. Clicking again would be
  refused the same, so the reply sends the member to whoever runs the
  bot, whose log says why.
  """
  @spec not_recorded() :: String.t()
  def not_recorded,
    do: "Janus could not record your interest. Ask whoever runs the bot to check its log."
end
