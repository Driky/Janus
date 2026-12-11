defmodule Bot.Discord.Domain.EventChoice do
  @moduledoc """
  How `/event view` suggests an event as a member types its name: an
  autocomplete choice, whose value is the event's ID, which the command
  then reads, and whose name is what the member sees, the event's title
  then its start date in its own zone, marked ` (tentative)` for a call
  for interest, as every card marks it (`EventCard.marking/1`), or in
  UTC, saying so, for a zone the bot does not know
  (`EventTime.local_date/1`), or that it has no date yet, then,
  for an event that is not open to the people who act on it (a draft, or
  one that took place, is settling up, done or cancelled), its status in
  words, such as `Board games · Sat 12 Dec 2026 · Cancelled`. A choice's name renders no
  timestamp markup, so the date is written in the event's zone, a plain
  date. Discord takes a name of at most 100 characters, so a title too
  long for it is cut on whole graphemes, ending in an ellipsis
  (`Bot.Discord.Domain.DiscordText.cut/2`), and the date and status after
  it always show.
  """

  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventId
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventTime

  @separator " · "

  # Discord takes a choice's name of 1 to 100 characters, counted in code
  # points.
  @max_name 100

  @typedoc "An autocomplete choice as Discord takes it: what it shows, and what it sends."
  @type t :: %{name: String.t(), value: String.t()}

  @doc """
  The event ID a member sent as the value of `/event view`'s name: the
  value of the choice they picked, or, when they sent what they typed
  without picking one, `:none`, since it names no event.
  """
  @spec picked_event_id(term()) :: {:ok, String.t()} | :none
  def picked_event_id(value), do: if(EventId.valid?(value), do: {:ok, value}, else: :none)

  @doc """
  The private answer to `/event view` sent with no event the member may
  see in the Discord server they run it in: text they typed without
  picking a suggestion, or an event gone, hidden from them, or of
  another Discord server.
  """
  @spec no_such_event() :: String.t()
  def no_such_event,
    do: "No event matches that name here. Pick one of the suggestions as you type."

  @doc "The choice that suggests the event of `entry`."
  @spec choice(EventListEntry.t()) :: t()
  def choice(%EventListEntry{event_id: event_id, title: title} = entry) do
    suffix =
      Enum.map_join(
        [date(entry.schedule) | status(entry.status)],
        &(@separator <> &1)
      )

    title_room = @max_name - DiscordText.character_count(suffix)
    %{name: DiscordText.cut(title, title_room) <> suffix, value: event_id}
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

  # A tentative date, a call for interest's until its date is set, is
  # marked as every card marks it (`EventCard.marking/1`).
  defp date(schedule), do: EventTime.local_date(schedule) <> EventCard.marking(schedule)
end
