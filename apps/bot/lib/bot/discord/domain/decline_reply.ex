defmodule Bot.Discord.Domain.DeclineReply do
  @moduledoc """
  The private reply to a member who clicked Can't make it on a status card
  (see `Bot.Discord.Domain.StatusCard`): that they are marked as not
  coming, or why their decline could not be recorded.
  """

  @doc """
  What a member whose decline the server recorded is told, privately:
  they are Declined, and come back the way anyone joins, with Interested.
  """
  @spec declined() :: String.t()
  def declined,
    do:
      "You are marked as not coming to this event. " <>
        "If you can make it after all, click Interested."
end
