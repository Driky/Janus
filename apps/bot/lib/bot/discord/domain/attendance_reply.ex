defmodule Bot.Discord.Domain.AttendanceReply do
  @moduledoc """
  The private reply to a member who clicked Going on a status card (see
  `Bot.Discord.Domain.StatusCard`): that they are Going, or why their
  attendance could not be recorded or confirmed.
  """

  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

  @doc "What a member whose attendance the server recorded is told, privately."
  @spec going() :: String.t()
  def going, do: "You are Going to this event."

  @doc """
  What a member is told, privately, when there is no event they may see:
  it was deleted, or they may not see it.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc """
  What a member is told, privately, when the event is a draft, which is
  its organizers' alone and takes no Going until it is published and
  scheduled.
  """
  @spec not_published() :: String.t()
  def not_published, do: "This event is not published yet."

  @doc """
  What a member is told, privately, when the event no longer takes Going:
  it took place, is settling up, done or cancelled.
  """
  @spec no_longer_open() :: String.t()
  def no_longer_open, do: "This event took place or was cancelled: Going is closed."

  @doc """
  What a member is told, privately, when they are not on the event's
  roster, having no participation in it or having declined: anyone joins
  it with Interested, then confirms Going, one who declined included.
  """
  @spec not_on_roster() :: String.t()
  def not_on_roster,
    do: "You are not on this event's roster yet: click Interested first, then Going."

  @doc """
  What a member is told, privately, when the event gauges interest or
  picks a date: its date may still move, so Going opens once it is
  scheduled.
  """
  @spec not_scheduled() :: String.t()
  def not_scheduled, do: "This event's date is not fixed yet: Going opens once it is scheduled."

  @doc """
  What a member is told, privately, when Janus could not confirm their
  attendance: the server could not be reached or failed, the acting
  Person could not be resolved, or the bot failed. Going may or may not
  have been recorded: a confirmation that timed out may have committed
  after all, and a crash may have come after the call reached the server.
  Clicking again is safe either way: the click is the member's latest
  answer, and the server records it only when it changes their status, a
  participant already Going being answered the same with nothing
  recorded.
  """
  @spec not_confirmed() :: String.t()
  def not_confirmed,
    do: "Janus could not confirm your attendance. Clicking Going again is safe."

  @doc """
  What a member is told, privately, when the server refused to record
  their attendance in a way that does not pass with time: it refused the
  bot's API token, no longer knows the acting Person, or gave a reason
  this bot does not know, as a newer server may. Clicking again would be
  refused the same, so the reply sends the member to whoever runs the
  bot, whose log says why.
  """
  @spec not_recorded() :: String.t()
  def not_recorded,
    do: "Janus could not record your attendance. Ask whoever runs the bot to check its log."

  @doc """
  What a member is told, privately, when the Going or Can't make it they
  clicked was drawn for a date the event no longer has (a request or a
  status card drawn before a reschedule): the server recorded nothing,
  and the reply gives the date the event has now, `schedule`, in its own
  zone and in theirs, and sends them to the buttons drawn for it, the
  latest request's or the status card's. With nil, the date the event has
  now not known (its read failed), the reply sends them to where it is
  shown. Can't make it's reply says the same (see
  `Bot.Discord.Domain.DeclineReply.date_changed/1`).
  """
  @spec date_changed(EventSchedule.t() | nil) :: String.t()
  def date_changed(nil = _schedule),
    do:
      "The date changed since this button was drawn. Nothing was recorded. The latest " <>
        "request and the status card show the new date: if you can make it, click Going " <>
        "again there; if not, click Can't make it there."

  def date_changed(%EventSchedule{} = schedule) do
    span = EventTime.local_span(schedule)
    for_viewer = EventTime.start_for_viewer(schedule)

    "The date changed since this button was drawn: the event is now on #{span}, " <>
      "which in your time zone is #{for_viewer}. Nothing was recorded. If you can make " <>
      "it, click Going again on the latest request or on the status card; if not, click " <>
      "Can't make it there."
  end
end
