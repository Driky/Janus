defmodule Bot.Discord.Domain.OverviewTab do
  @moduledoc """
  The Overview tab of the personal event view: the private card one
  Person sees for one event when they click Details on its status card.
  So far it is the view's only tab; the others come with their stories.

  It shows the event's title, when it takes place, in its own time zone
  and in the viewer's (Discord timestamp markup), and how long it lasts,
  where it takes place, who is on the roster, grouped by participation
  status as the server gives it (those Going, the attendees, then those
  Interested), and the viewer's own status: Going or Interested, that they
  can't make it when they declined, or that they are not on the roster
  yet. Each group is named with how many it lists, counted from the
  roster, which leaves out a participant whose Person is gone; the status
  card shows the server's participation counts instead, which count every
  participant and are read apart from the roster, so the two can briefly
  disagree. Its controls (Change RSVP, plus-ones, Refresh) come with their
  stories.
  """

  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant

  # The participation statuses on the roster, each a group of its own, in
  # this order: the attendees first.
  @roster_statuses ["going", "interested"]

  @typedoc "The tab as an embed's parts: title, fields and footer."
  @type t :: %{title: String.t(), fields: [EventCard.field()], footer: String.t()}

  # Discord refuses an embed whose title, field names, field values and
  # footer add up to more than 6000 characters, and nothing here checks
  # the total: each part is bounded instead. Worst cases today: the title
  # 256 (cut), When about 150 (a span over two days in a long zone name,
  # then the viewer's timestamps), Duration about 40, Place 1024 (cut),
  # the Going and Interested groups 1024 each (cut on a whole entry), Your
  # status 30, the field names about 70 and the footer 8: about 3,650 in
  # all. Every field value at its 1024 would pass 6000 (7 fields), but
  # When, Duration and Your status are short by construction; a story that
  # adds a group or a long field must check this budget again.
  @doc "The Overview tab of `view`, as the server gives it."
  @spec card(PersonalEventView.t()) :: t()
  def card(%PersonalEventView{event: event} = view) do
    %{
      title: EventCard.title(event.title),
      fields:
        schedule_fields(event.mode, event.schedule) ++
          [EventCard.field("Place", place(event.place))] ++
          roster_fields(view.roster) ++
          [EventCard.field("Your status", your_status(view.participation_status))],
      footer: "Overview"
    }
  end

  @doc """
  What the member is told, privately, when there is no event they may
  see: it was deleted, or they may not see it, which the server does not
  tell apart.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc """
  What the member is told, privately, when their view could not be shown:
  the server could not be reached or failed, or could not say who acts
  (`:unavailable`), refused (`:rejected`), or the bot failed
  (`:crashed`). Clicking Details again is safe, since it only reads.
  """
  @spec not_shown(:unavailable | :rejected | :crashed) :: String.t()
  def not_shown(:unavailable),
    do:
      "Could not show this event: the server could not be reached or failed. " <>
        "Try again in a moment."

  def not_shown(:rejected),
    do:
      "Could not show this event: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def not_shown(:crashed),
    do:
      "Could not show this event: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  # An event with no start yet, such as a call for interest, has nothing
  # to show in either zone, nor a duration. The date poll, which will have
  # no start either until its date is chosen, must revisit this.
  defp schedule_fields(_mode, nil), do: [EventCard.field("When", "No date yet.")]

  defp schedule_fields(mode, %EventSchedule{} = schedule),
    do: EventCard.schedule_fields(mode, schedule)

  # Nothing sets a place yet, and Discord refuses a field whose value is
  # empty once trimmed, so a blank place is shown as none. A place longer
  # than a field takes is cut to it.
  defp place(nil), do: "No place set yet."

  defp place(place) do
    if String.trim(place) == "", do: place(nil), else: place
  end

  # One group per status on the roster, Going then Interested, each shown
  # even while nobody is in it. The generated client refuses a status the
  # API does not list, so the roster holds only these.
  defp roster_fields(roster) do
    for status <- @roster_statuses do
      participants = Enum.filter(roster, &(&1.status == status))
      EventCard.field("#{in_words(status)} (#{length(participants)})", names(participants))
    end
  end

  # Discord refuses a field with an empty value.
  defp names([]), do: "Nobody yet."

  defp names(participants) do
    participants
    |> Enum.map(fn %RosterParticipant{} = participant ->
      EventCard.person(participant.discord_user_id, participant.display_name)
    end)
    |> EventCard.names_that_fit()
  end

  # Interested, Going and Can't make it are on the status card, so the tab
  # offers no button for them. A Declined viewer is off the roster, which
  # the groups list, so their status is said in words of its own.
  defp your_status(nil), do: "You are not on the roster yet."
  defp your_status("declined"), do: "You can't make it."
  defp your_status(status), do: in_words(status)

  # A status as the server names it, in words: `interested` is
  # "Interested", `going` "Going".
  defp in_words(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
