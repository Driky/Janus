defmodule Bot.Discord.Domain.AttendanceReply do
  @moduledoc """
  The private reply to a member who clicked Going on a status card (see
  `Bot.Discord.Domain.StatusCard`): that they are Going, or why their
  attendance could not be recorded or confirmed.
  """

  @doc """
  What a member is told, privately, when they have no participation in
  the event: anyone joins its roster with Interested, then confirms Going.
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
  have been recorded: a confirmation whose attempts both timed out may
  have committed after all, and a crash may have come after the call
  reached the server. Clicking again is safe either way, since the server
  answers a repeat confirmation the same and records nothing more.
  """
  @spec not_confirmed() :: String.t()
  def not_confirmed,
    do: "Janus could not confirm your attendance. Clicking Going again is safe."
end
