defmodule Bot.Discord.Domain.OverviewTab do
  @moduledoc """
  The Overview tab of the personal event view: the private card one
  Person sees for one event when they click Details on its status card.
  So far it is the view's only tab; the others come with their stories.

  It shows the event's title, when it takes place, in its own time zone
  and in the viewer's (Discord timestamp markup), and how long it lasts,
  where it takes place, who is on the roster, grouped by participation
  status as the server gives it, and the viewer's own status. Its
  controls (Change RSVP, plus-ones, Refresh) come with their stories.
  """

  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant

  # The participation statuses on the roster, each a group of its own, in
  # this order. Going joins them with the story that adds it.
  @roster_statuses ["interested"]

  @typedoc "The tab as an embed's parts: title, fields and footer."
  @type t :: %{title: String.t(), fields: [EventCard.field()], footer: String.t()}

  @doc "The Overview tab of `view`, as the server gives it."
  @spec card(PersonalEventView.t()) :: t()
  def card(%PersonalEventView{event: event} = view) do
    %{
      title: EventCard.title(event.title),
      fields:
        schedule_fields(event.schedule) ++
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
  defp schedule_fields(nil), do: [EventCard.field("When", "No date yet.")]
  defp schedule_fields(%EventSchedule{} = schedule), do: EventCard.schedule_fields(schedule)

  # Nothing sets a place yet, and Discord refuses a field with an empty
  # value. A place longer than a field takes is cut to it.
  defp place(nil), do: "No place set yet."
  defp place(place), do: place

  # One group per status on the roster, so far Interested only, shown
  # even while nobody is in it. The server deploys before the bot, so it
  # can give a status this bot does not know yet: its participants are
  # grouped after, in the order the status first appears, rather than
  # dropped.
  defp roster_fields(roster) do
    statuses = Enum.uniq(@roster_statuses ++ Enum.map(roster, & &1.status))

    for status <- statuses do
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

  # Interested is on the status card, so the tab offers no button for it.
  defp your_status(nil), do: "You are not on the roster yet."
  defp your_status(status), do: in_words(status)

  # A status as the server names it, in words: `interested` is
  # "Interested".
  defp in_words(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
