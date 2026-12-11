defmodule Bot.Discord.Domain.EventChoice do
  @moduledoc """
  How `/event view` suggests an event as a member types its name: an
  autocomplete choice, whose value is the event's ID, which the command
  then reads, and whose name is what the member sees, the event's title
  then its start date in its own zone, or that it has no date yet, then,
  for an event that is not open to the people who act on it (a draft, or
  one that took place, is settling up, done or cancelled), its status in
  words, such as `Board games · Sat 12 Dec 2026 · Cancelled`. A choice's name renders no
  timestamp markup, so the date is written in the event's zone, a plain
  date.
  """

  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventTime

  @separator " · "

  @typedoc "An autocomplete choice as Discord takes it: what it shows, and what it sends."
  @type t :: %{name: String.t(), value: String.t()}

  @doc "The choice that suggests the event of `entry`."
  @spec choice(EventListEntry.t()) :: t()
  def choice(%EventListEntry{event_id: event_id, title: title} = entry) do
    name = Enum.join([title, date(entry.schedule) | status(entry.status)], @separator)
    %{name: name, value: event_id}
  end

  # The statuses of an event open to the people who act on it, which go
  # without saying.
  @open ["gauging_interest", "picking_a_date", "scheduled"]

  # Any other, in words: `took_place` is `Took place`.
  defp status(status) when status in @open, do: []
  defp status(status), do: [status |> String.replace("_", " ") |> String.capitalize()]

  # A call for interest with no date yet, or a date poll still open, has
  # no start.
  defp date(nil = _schedule), do: "no date"
  defp date(schedule), do: EventTime.local_date(schedule)
end
