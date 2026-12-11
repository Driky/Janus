defmodule Bot.Discord.Domain.EventList do
  @moduledoc """
  The event list `/events` shows: a private card listing one page of the
  events of a Discord server as the viewer may see them, newest drafted
  first, each in a field of its own, named by its title, with when it
  starts in the viewer's own zone (Discord timestamp markup), its status
  in words and the viewer's own status.
  """

  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Domain.EventTime

  # The most characters of a title, escaped, naming an event's field,
  # fewer than the 256 Discord takes, to keep the card within its 6000.
  @max_name 100

  @typedoc "The card as an embed's parts (title and fields)."
  @type t :: %{title: String.t(), fields: [EventCard.field()]}

  @doc """
  The card of `page`, the first page of the list (`:first`) or one paged
  to (`:paged`).
  """
  @spec card(EventListPage.t(), :first | :paged) :: t()
  def card(%EventListPage{entries: entries}, _which) do
    %{title: "Events", fields: Enum.map(entries, &field/1)}
  end

  defp field(%EventListEntry{} = entry) do
    EventCard.field(
      DiscordText.escape_markdown_within(entry.title, @max_name),
      starts(entry.mode, entry.schedule) <>
        "\n" <>
        in_words(entry.status) <> " · Your status: " <> your_status(entry.participation_status)
    )
  end

  # A call for interest with no date yet, or a date poll still open, has
  # no start.
  defp starts(_mode, nil = _schedule), do: "No date yet"

  # A call for interest's date is tentative, marked as every card marks
  # it (`EventCard.marking/1`).
  defp starts(mode, schedule), do: EventTime.start_for_viewer(schedule) <> EventCard.marking(mode)

  defp your_status(nil = _no_participation), do: "Not on the roster"
  defp your_status(status), do: in_words(status)

  # A status as the server names it, in words: `took_place` is "Took
  # place".
  defp in_words(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
