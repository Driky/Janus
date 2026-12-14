defmodule Bot.Discord.Domain.EventTime do
  @moduledoc """
  How the bot writes when an event takes place, on every card that shows
  it: the private setup card now, the public status card later.

  The server sends UTC instants and the zone's name; this module writes
  them on the wall clock of the event's zone, with the time zone database
  Elixir is configured with (`config :elixir, :time_zone_database`).
  """

  alias Bot.Discord.Domain.EventSchedule

  @day "%a %-d %b %Y"
  @day_and_time "%a %-d %b %Y, %H:%M"
  @time "%H:%M"

  @doc """
  When the event takes place, in its own zone, compactly, such as
  `Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris`, with the end's day too
  when it ends on another day there:
  `Sat 12 Dec 2026, 19:00 to Sun 13 Dec 2026, 02:00, Europe/Paris`. A zone
  the bot's database does not know is written in UTC, saying so.
  """
  @spec local_span(EventSchedule.t()) :: String.t()
  def local_span(%EventSchedule{} = schedule) do
    {zone_label, starts_at, ends_at} = on_wall_clock(schedule)

    end_format = if same_day?(starts_at, ends_at), do: @time, else: @day_and_time

    Calendar.strftime(starts_at, @day_and_time) <>
      " to " <> Calendar.strftime(ends_at, end_format) <> ", " <> zone_label
  end

  @doc """
  The day the event starts on, in its own zone, such as `Sat 12 Dec 2026`,
  for a text that renders no timestamp markup. A zone the bot's database
  does not know gives the day in UTC, saying so: `Fri 11 Dec 2026 UTC`.
  """
  @spec local_date(EventSchedule.t()) :: String.t()
  def local_date(%EventSchedule{time_zone: time_zone} = schedule) do
    case on_wall_clock(schedule) do
      {^time_zone, starts_at, _ends_at} -> Calendar.strftime(starts_at, @day)
      {zone_label, starts_at, _ends_at} -> Calendar.strftime(starts_at, @day) <> " " <> zone_label
    end
  end

  @doc """
  The start as Discord timestamp markup, which each viewer's Discord
  writes in their own zone and language: the full date and time, then how
  long from now, such as `<t:1797098400:F> (<t:1797098400:R>)`. Discord
  renders it in a message's content, an embed's description and its
  fields' values, not in titles, labels or form fields.
  """
  @spec start_for_viewer(EventSchedule.t()) :: String.t()
  def start_for_viewer(%EventSchedule{starts_at: starts_at}), do: instant_for_viewer(starts_at)

  @doc """
  The moments `instants`, in order, on the wall clock of `time_zone`,
  each to the minute, such as `Sat 13 Jun 2099, 18:00`, with the name of
  the zone they are written in: `time_zone`, or `UTC` for a zone the
  bot's database does not know, whose moments are written in UTC.
  """
  @spec local_moments([DateTime.t()], String.t()) :: {zone_label :: String.t(), [String.t()]}
  def local_moments(instants, time_zone) do
    shifted = Enum.map(instants, &DateTime.shift_zone(&1, time_zone))

    {zone_label, on_wall_clock} =
      if Enum.all?(shifted, &match?({:ok, _moment}, &1)),
        do: {time_zone, Enum.map(shifted, fn {:ok, moment} -> moment end)},
        else: {"UTC", instants}

    {zone_label, Enum.map(on_wall_clock, &Calendar.strftime(&1, @day_and_time))}
  end

  @doc """
  The moment `instant` as Discord timestamp markup, compactly, for a line
  of a list: the date and time in the viewer's own zone and language,
  such as `<t:4085049600:f>`.
  """
  @spec moment_for_viewer(DateTime.t()) :: String.t()
  def moment_for_viewer(instant), do: "<t:#{DateTime.to_unix(instant)}:f>"

  @doc """
  The moment `instant` as Discord timestamp markup, as `start_for_viewer/1`
  writes a start: the full date and time, then how long from now.
  """
  @spec instant_for_viewer(DateTime.t()) :: String.t()
  def instant_for_viewer(instant) do
    unix = DateTime.to_unix(instant)
    "<t:#{unix}:F> (<t:#{unix}:R>)"
  end

  @doc """
  A duration in minutes, in words: its days, hours and minutes, leaving
  out those that are zero, such as `2 hours 30 minutes` or `1 day`.
  """
  @spec duration(pos_integer()) :: String.t()
  def duration(minutes) when is_integer(minutes) and minutes > 0 do
    [
      {div(minutes, 1_440), "day"},
      {minutes |> rem(1_440) |> div(60), "hour"},
      {rem(minutes, 60), "minute"}
    ]
    |> Enum.reject(fn {count, _unit} -> count == 0 end)
    |> Enum.map_join(" ", fn
      {1, unit} -> "1 #{unit}"
      {count, unit} -> "#{count} #{unit}s"
    end)
  end

  # The server's time zone database may know a zone the bot's does not yet,
  # when the server was built with a newer one: the instants then show in
  # UTC, saying so.
  defp on_wall_clock(%EventSchedule{time_zone: time_zone} = schedule) do
    with {:ok, starts_at} <- DateTime.shift_zone(schedule.starts_at, time_zone),
         {:ok, ends_at} <- DateTime.shift_zone(schedule.ends_at, time_zone) do
      {time_zone, starts_at, ends_at}
    else
      {:error, _reason} -> {"UTC", schedule.starts_at, schedule.ends_at}
    end
  end

  defp same_day?(starts_at, ends_at),
    do: Date.compare(DateTime.to_date(starts_at), DateTime.to_date(ends_at)) == :eq
end
