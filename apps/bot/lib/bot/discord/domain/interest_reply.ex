defmodule Bot.Discord.Domain.InterestReply do
  @moduledoc """
  The private reply to a member who clicked Interested on a status card
  (see `Bot.Discord.Domain.StatusCard`): that they are on the event's
  roster, or why their interest was not recorded.
  """

  @doc "What a member whose interest the server recorded is told, privately."
  @spec interested() :: String.t()
  def interested, do: "You are Interested in this event, and on its roster."
end
