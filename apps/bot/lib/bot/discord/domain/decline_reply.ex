defmodule Bot.Discord.Domain.DeclineReply do
  @moduledoc """
  The private reply to a member who clicked Can't make it on a status card
  (see `Bot.Discord.Domain.StatusCard`): that they are marked as not
  coming, or why their decline could not be recorded, a member who
  withdrew included.
  """

  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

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

  @doc """
  What a member is told, privately, when they withdrew from the event:
  the server keeps that they withdrew, so Can't make it is refused, and
  they come back with Interested, on their own, while the event accepts
  new attendees.
  """
  @spec withdrawn() :: String.t()
  def withdrawn,
    do: "You withdrew from this event. If you want to come back, click Interested."

  @doc """
  What a member is told, privately, when Janus could not record their
  decline: the server could not be reached or failed, the acting Person
  could not be resolved, or the bot failed. The decline may or may not
  have been recorded: one that timed out may have committed after all,
  and a crash may have come after the call reached the server. Clicking
  again is safe either way: the click is the member's latest answer, and
  the server records it only when it changes their status, a Person
  already Declined being answered the same with nothing recorded.
  """
  @spec not_confirmed() :: String.t()
  def not_confirmed,
    do: "Janus could not mark you as not coming. Clicking Can't make it again is safe."

  @doc """
  What a member is told, privately, when the server refused to record
  their decline in a way that does not pass with time: it refused the
  bot's API token, no longer knows the acting Person, or gave a reason
  this bot does not know, as a newer server may. Clicking again would be
  refused the same, so the reply sends the member to whoever runs the
  bot, whose log says why.
  """
  @spec not_recorded() :: String.t()
  def not_recorded,
    do:
      "Janus could not record that you can't make it. Ask whoever runs the bot to check its log."

  @doc """
  What a member is told, privately, when the Can't make it they clicked
  was drawn for a date the event no longer has: nothing was recorded, the
  date the event has now, given the event's `schedule` (`nil` when it
  could not be read, the reply then saying where it is shown), and to
  answer again for it on the latest request or the status card, Can't
  make it again, the answer they gave, or Going.
  """
  @spec date_changed(EventSchedule.t() | nil) :: String.t()
  def date_changed(nil = _schedule),
    do:
      "The date changed since this button was drawn. Nothing was recorded. The latest " <>
        "request and the status card show the new date: if you still can't make it, click " <>
        "Can't make it again there; if you can, click Going there."

  def date_changed(%EventSchedule{} = schedule) do
    span = EventTime.local_span(schedule)
    for_viewer = EventTime.start_for_viewer(schedule)

    "The date changed since this button was drawn: the event is now on #{span}, " <>
      "which in your time zone is #{for_viewer}. Nothing was recorded. If you still " <>
      "can't make it, click Can't make it again on the latest request or on the status " <>
      "card; if you can, click Going there."
  end
end
