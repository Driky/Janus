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
end
