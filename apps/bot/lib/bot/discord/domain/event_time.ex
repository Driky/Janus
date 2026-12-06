defmodule Bot.Discord.Domain.EventTime do
  @moduledoc """
  How the bot writes when an event takes place, on every card that shows
  it: the private setup card now, the public status card later.

  The server sends UTC instants and the zone's name; this module writes
  them on the wall clock of the event's zone, with the time zone database
  Elixir is configured with (`config :elixir, :time_zone_database`).
  """

  alias Bot.Discord.Domain.EventSchedule

  @doc """
  When the event takes place, in its own zone, compactly, such as
  `Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris`.
  """
  @spec local_span(EventSchedule.t()) :: String.t()
  def local_span(%EventSchedule{} = schedule) do
    starts_at = DateTime.shift_zone!(schedule.starts_at, schedule.time_zone)
    ends_at = DateTime.shift_zone!(schedule.ends_at, schedule.time_zone)

    Calendar.strftime(starts_at, "%a %-d %b %Y, %H:%M") <>
      " to " <> Calendar.strftime(ends_at, "%H:%M") <> ", " <> schedule.time_zone
  end
end
