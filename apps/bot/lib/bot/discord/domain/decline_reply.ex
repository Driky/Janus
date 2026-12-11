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

  @doc """
  What a member is told, privately, when there is no event they may see:
  it was deleted, or they may not see it.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc """
  What a member is told, privately, when the event is a draft, which is
  its organizers' alone and takes no answer until it is published.
  """
  @spec not_published() :: String.t()
  def not_published, do: "This event is not published yet."

  @doc """
  What a member is told, privately, when the event no longer takes a
  decline: it took place, is settling up, done or cancelled.
  """
  @spec no_longer_open() :: String.t()
  def no_longer_open, do: "This event took place or was cancelled: it takes no more answers."
end
