defmodule Bot.Discord.Domain.EventList do
  @moduledoc """
  The event list `/events` shows: a private card listing one page of the
  events of a Discord server as the viewer may see them, at most 25,
  newest drafted first, as the server pages them
  (`Bot.Discord.Domain.EventListPage`).

  Each event is a field of its own, named by its title, its markdown
  escaped so it shows as typed, with when it starts in the viewer's own
  zone (Discord timestamp markup), marked tentative for a call for
  interest as every card marks it (`EventCard.marking/1`), or that it has
  no date yet; its status in words; and the viewer's own status in it
  (Interested, Going, or that they can't make it), or that they are not
  on the roster.

  Under it, a dropdown (`open_listed_event`, tied to no event) opens the
  viewer's personal event view of the event picked, each option the
  event's title, its date in its own zone (an option renders no
  timestamp markup) and its status, its value the event's ID. Then
  Newer (`list_newer_events:<event_id>`, the page's newest event) when
  newer events lie beyond the page, Older
  (`list_older_events:<event_id>`, its oldest) when older ones do, and
  Refresh (`refresh_event_list`, tied to no event), which shows the first
  page again. The list is a private card, a snapshot, so every click
  reads the server again.

  A first page with no event says the Discord server has none yet, with
  nothing to click; a page paged to that holds none says there are no
  more events this way, with Refresh alone.

  The web app has no event pages yet, so the list carries no link to the
  same view there.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventListEntry
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Domain.EventTime

  # The most characters of a title, escaped, naming an event's field,
  # fewer than the 256 Discord takes, to keep the card within its 6000.
  @max_name 100

  # Never renamed: the lists already shown carry it (see the README's
  # "Buttons").
  @open "open_listed_event"

  @newer "list_newer_events"
  @older "list_older_events"
  @refresh "refresh_event_list"

  @typedoc "A button under the list: its label and the ID it carries."
  @type control :: %{label: String.t(), button_id: ButtonId.t()}

  @typedoc "An option of the dropdown: what it shows and the event's ID it sends."
  @type option :: %{label: String.t(), description: String.t(), value: String.t()}

  @typedoc """
  The dropdown under the list: the ID it carries, tied to no event, its
  placeholder and its options, one per event of the page.
  """
  @type picker :: %{button_id: ButtonId.t(), placeholder: String.t(), options: [option(), ...]}

  # Discord takes an option's label and description of at most 100
  # characters.
  @max_option 100

  @typedoc "The card as an embed's parts (title and fields) and the dropdown under it."
  @type t :: %{
          title: String.t(),
          description: String.t() | nil,
          fields: [EventCard.field()],
          picker: picker() | nil,
          controls: [control()]
        }

  @doc """
  The action of the dropdown that opens an event of the list, tied to no
  event: the option picked carries the event's ID. Never renamed.
  """
  @spec open_action() :: String.t()
  def open_action, do: @open

  @doc """
  The action of the Newer button, tied to the newest event of the page
  it sits under: a click shows the events drafted right after it. Never
  renamed.
  """
  @spec newer_action() :: String.t()
  def newer_action, do: @newer

  @doc """
  The action of the Older button, tied to the oldest event of the page
  it sits under: a click shows the events drafted right before it. Never
  renamed.
  """
  @spec older_action() :: String.t()
  def older_action, do: @older

  @doc """
  The action of the list's Refresh button, tied to no event: a click
  shows the first page again, read anew. Never renamed.
  """
  @spec refresh_action() :: String.t()
  def refresh_action, do: @refresh

  @doc """
  What the member is told, privately, when the list could not be shown:
  the server could not be reached or failed, or could not say who acts
  (`:unavailable`), refused (`:rejected`), or the bot failed
  (`:crashed`). Running `/events` again is safe, since it only reads.
  """
  @spec not_shown(:unavailable | :rejected | :crashed) :: String.t()
  def not_shown(:unavailable),
    do:
      "Could not show the events: the server could not be reached or failed. " <>
        "Try again in a moment."

  def not_shown(:rejected),
    do:
      "Could not show the events: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def not_shown(:crashed),
    do:
      "Could not show the events: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when a click of Newer, Older or
  Refresh left the list as it was: the server could not be reached or
  failed, or could not say who acts (`:unavailable`), refused
  (`:rejected`), or the bot failed (`:crashed`). Clicking again is safe,
  since it only reads.
  """
  @spec not_redrawn(:unavailable | :rejected | :crashed) :: String.t()
  def not_redrawn(:unavailable),
    do:
      "Could not update this list: the server could not be reached or failed. " <>
        "Try again in a moment."

  def not_redrawn(:rejected),
    do:
      "Could not update this list: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def not_redrawn(:crashed),
    do:
      "Could not update this list: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  The card of `page`, the first page of the list (`:first`) or one paged
  to (`:paged`).
  """
  #
  # Discord refuses an embed whose title, description, field names and
  # values add up to more than 6000 characters, and nothing here checks
  # the total: each part is bounded instead. A page holds at most 25
  # events, a field each, within Discord's 25 fields. Worst cases: the
  # title 6; a field's name 100 (the escaped title, cut); its value about
  # 105 (the viewer's timestamps of a start in year 9999, 39, with
  # " (tentative)", 12, then the status, at most 16, and the viewer's,
  # at most 30, with their separators); so about 5,140 in all, well
  # within 6000. An empty page's description is under 40. The viewer's
  # status is at most "Not on the roster", 17: "Can't make it" is 13,
  # "Withdrawn" 9, and a participation status the stories to come add
  # (Removed) must be no longer to keep within this budget.
  # An option's label is the title cut to 100; its description, a plain
  # date (at most 31, in UTC with " (tentative)") and a status, is under
  # 55, so it needs no cut. A property test checks these limits.
  @spec card(EventListPage.t(), :first | :paged) :: t()
  # Discord refuses a dropdown with no option, and an empty first page
  # has nothing to page to.
  def card(%EventListPage{entries: []}, :first),
    do: %{
      title: "Events",
      description: "No events in this Discord server yet.",
      fields: [],
      picker: nil,
      controls: []
    }

  # The page was read when Newer or Older was clicked, and the events the
  # page they sat under said lay beyond may be gone for the viewer by
  # then: nothing hides an event once seen yet, but the server answers
  # whatever lies beyond the cursor at click time. No event carries a way
  # further, and Refresh shows the first page again.
  def card(%EventListPage{entries: []}, :paged),
    do: %{
      title: "Events",
      description: "No more events this way.",
      fields: [],
      picker: nil,
      controls: [control("Refresh", @refresh)]
    }

  def card(%EventListPage{entries: entries} = page, _which) do
    {:ok, open_id} = ButtonId.new(@open)

    %{
      title: "Events",
      description: nil,
      fields: Enum.map(entries, &field/1),
      picker: %{
        button_id: open_id,
        placeholder: "Open an event",
        options: Enum.map(entries, &option/1)
      },
      controls: newer(page) ++ older(page) ++ [control("Refresh", @refresh)]
    }
  end

  defp newer(%EventListPage{has_newer: true, entries: [newest | _older]}),
    do: [control("Newer", @newer, newest.event_id)]

  defp newer(_page), do: []

  defp older(%EventListPage{has_older: true, entries: [_ | _] = entries}),
    do: [control("Older", @older, List.last(entries).event_id)]

  defp older(_page), do: []

  defp control(label, action) do
    {:ok, button_id} = ButtonId.new(action)
    %{label: label, button_id: button_id}
  end

  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end

  # An option renders no timestamp markup, so the date is written in the
  # event's zone, a plain date (`EventTime.local_date/1`).
  defp option(%EventListEntry{} = entry) do
    %{
      label: DiscordText.cut(entry.title, @max_option),
      description: date(entry.mode, entry.schedule) <> " · " <> in_words(entry.status),
      value: entry.event_id
    }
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

  defp date(_mode, nil = _schedule), do: "No date yet"
  defp date(mode, schedule), do: EventTime.local_date(schedule) <> EventCard.marking(mode)

  # A Declined viewer answered Can't make it, and is told so in the
  # words of the button, as the Overview tab tells them; a Withdrawn one
  # reads Withdrawn, as the server names it.
  defp your_status(nil = _no_participation), do: "Not on the roster"
  defp your_status("declined"), do: "Can't make it"
  defp your_status(status), do: in_words(status)

  # A status as the server names it, in words: `took_place` is "Took
  # place".
  defp in_words(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
