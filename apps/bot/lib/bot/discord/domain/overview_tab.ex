defmodule Bot.Discord.Domain.OverviewTab do
  @moduledoc """
  The Overview tab of the personal event view: the private card one
  Person sees for one event when they click Details on its status card,
  redrawn in place by the tab's Refresh.
  So far it is the view's only tab; the others come with their stories.

  It shows the event's title, when it takes place, in its own time zone
  and in the viewer's (Discord timestamp markup), and how long it lasts,
  where it takes place, who is on the roster, grouped by participation
  status as the server gives it (those Going, the attendees, then those
  Interested), and the viewer's own status: Going or Interested, that they
  can't make it when they declined, that they withdrew and that Interested
  on the status card brings them back, or that they are not on the roster
  yet. Each group is named with how many it lists, counted from the
  roster, which leaves out a participant whose Person is gone; the status
  card shows the server's participation counts instead, which count every
  participant and are read apart from the roster, so the two can briefly
  disagree.

  Its Dates button (`show_dates_tab:<event_id>`), on every status, draws
  the Dates tab (`Bot.Discord.Domain.DatesTab`) in its place: the
  event's current date poll, or that none was opened.

  After it, one of the event's organizers, whether or not they drafted it,
  is offered Setup card (`open_setup_card:<event_id>`) once the event is
  published, whatever its status since: a click answers with the event's
  setup card (`Bot.Discord.Domain.SetupCard`) in a private message of its
  own, this tab left as it is. The setup card is an ephemeral message,
  gone once dismissed or once Discord reloads, and this is the way back
  to it. A draft, which its organizers open here from the event list or
  `/event view`, offers none: its card is the one drafting drew.

  The tab is a private card, a snapshot, so it offers Refresh
  (`refresh_event_view:<event_id>`) on every status, a cancelled event's
  included, since its view is still readable: a click reads the view
  again and redraws the tab in place. Just before it, a viewer Interested or
  Going is offered Withdraw (`withdraw:<event_id>`), in the danger style,
  while the event is gauging interest, picking a date or scheduled: a
  click withdraws them, which tells the organizers, and redraws the tab in
  place. Its other controls (Change RSVP, plus-ones) come with their
  stories.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant

  # The participation statuses on the roster, each a group of its own, in
  # this order: the attendees first.
  @roster_statuses ["going", "interested"]

  # The event statuses in which the server takes a withdrawal: published,
  # and before it took place or was cancelled. A draft has no roster, so
  # no viewer of one is on it.
  @taking_withdrawal ["gauging_interest", "picking_a_date", "scheduled"]

  # Never renamed: the tabs already shown carry them (see the README's
  # "Buttons").
  @refresh "refresh_event_view"
  @withdraw "withdraw"
  @open_setup_card "open_setup_card"

  @typedoc """
  A button under the tab: its label, the ID it carries, and the danger
  style for one whose effect is public and is not taken back.
  """
  @type control :: %{
          required(:label) => String.t(),
          required(:button_id) => ButtonId.t(),
          optional(:style) => :danger
        }

  @typedoc "The tab as an embed's parts (title, fields and footer) and the buttons under it, in order."
  @type t :: %{
          title: String.t(),
          fields: [EventCard.field()],
          footer: String.t(),
          controls: [control(), ...]
        }

  @doc """
  The action of the tab's Refresh button, tied to the event, which reads
  the view again and redraws the tab in place. Never renamed.
  """
  @spec refresh_action() :: String.t()
  def refresh_action, do: @refresh

  @doc """
  The action of the tab's Withdraw button, tied to the event, which
  withdraws the viewer from it and redraws the tab in place. Never
  renamed.
  """
  @spec withdraw_action() :: String.t()
  def withdraw_action, do: @withdraw

  @doc """
  The action of the tab's Setup card button, tied to the event, which
  answers an organizer with the event's setup card in a private message of
  its own. Never renamed.
  """
  @spec open_setup_card_action() :: String.t()
  def open_setup_card_action, do: @open_setup_card

  # Discord refuses an embed whose title, field names, field values and
  # footer add up to more than 6000 characters, and nothing here checks
  # the total: each part is bounded instead. Worst cases today: the title
  # 256 (cut), When about 150 (a span over two days in a long zone name,
  # then the viewer's timestamps), Duration about 40, Place 1024 (cut),
  # the Going and Interested groups 1024 each (cut on a whole entry), Your
  # status 72 (a Withdrawn viewer's), the field names about 70 and the
  # footer 8: about 3,700 in
  # all. An event picking a date shows its date poll in place of When:
  # at most 25 date options of 41 characters a line, about 1,050 over two
  # fields, and its deadline, about 150, so about 4,800 in all. Every
  # field value at its 1024 would pass 6000 (7 fields), but When, Duration
  # and Your status are short by construction; a story that adds a group
  # or a long field must check this budget again.
  @doc "The Overview tab of `view`, as the server gives it."
  @spec card(PersonalEventView.t()) :: t()
  def card(%PersonalEventView{event: event} = view) do
    %{
      title: EventCard.title(event.title),
      fields:
        date_fields(event) ++
          [EventCard.field("Place", EventCard.place(event.place))] ++
          roster_fields(view.roster) ++
          [EventCard.field("Your status", your_status(view.participation_status))],
      footer: "Overview",
      controls:
        [control("Dates", DatesTab.open_action(), event.event_id)] ++
          setup_card_controls(event, view.person_id) ++
          withdraw_controls(view.participation_status, event) ++
          [control("Refresh", @refresh, event.event_id)]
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

  @doc """
  What the member is told, privately, when the Dates tab's Overview
  button could not draw this tab in its place, the Dates tab left as it
  was, for the reasons `refresh_failure/1` gives. Clicking again is safe,
  since it only reads.
  """
  @spec not_drawn_in_place(:unavailable | :rejected | :crashed) :: String.t()
  def not_drawn_in_place(:unavailable),
    do:
      "Could not show the Overview tab: the server could not be reached or failed. " <>
        "Try again in a moment."

  def not_drawn_in_place(:rejected),
    do:
      "Could not show the Overview tab: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def not_drawn_in_place(:crashed),
    do:
      "Could not show the Overview tab: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when a refresh of the tab failed
  and the tab was left as it was: the server could not be reached or
  failed, or could not say who acts (`:unavailable`), refused
  (`:rejected`), or the bot failed (`:crashed`). Clicking Refresh again is
  safe, since it only reads.
  """
  @spec refresh_failure(:unavailable | :rejected | :crashed) :: String.t()
  def refresh_failure(:unavailable),
    do:
      "Could not refresh this tab: the server could not be reached or failed. " <>
        "Try again in a moment."

  def refresh_failure(:rejected),
    do:
      "Could not refresh this tab: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def refresh_failure(:crashed),
    do:
      "Could not refresh this tab: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  # An event with no start yet and no date poll, such as a call for
  # interest, has nothing to show in either zone, nor a duration. One
  # picking a date shows its date poll.
  defp date_fields(%Event{} = event) do
    case EventCard.date_fields(event) do
      [] -> [EventCard.field("When", "No date yet.")]
      fields -> fields
    end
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
  # offers no button for them. A Declined or Withdrawn viewer is off the
  # roster, which the groups list, so their status is said in words of its
  # own.
  defp your_status(nil), do: "You are not on the roster yet."
  defp your_status("declined"), do: "You can't make it."

  # A Withdrawn viewer comes back the way anyone joins, with Interested on
  # the status card, which the tab does not offer; the server takes them
  # back while the event accepts new attendees.
  defp your_status("withdrawn"),
    do: "You withdrew. Click Interested on the event's status card to come back."

  defp your_status(status), do: in_words(status)

  # Setup card is for the event's organizers alone, the only ones who act on
  # it, once it is published: a draft, and one cancelled before it was
  # published, has no forum post reference.
  defp setup_card_controls(%Event{forum_post: %EventForumPost{}} = event, person_id) do
    if Event.organized_by?(event, person_id),
      do: [control("Setup card", @open_setup_card, event.event_id)],
      else: []
  end

  defp setup_card_controls(%Event{forum_post: nil}, _person_id), do: []

  # Withdraw is for a viewer on the roster, of an event that still takes a
  # withdrawal: one off the roster has nothing to withdraw from, and an
  # event that took place, is settling up, done or cancelled keeps its
  # roster as it was, which the server would refuse. The notice it posts
  # in the event post is public and is not taken back, so it is drawn in
  # the danger style.
  defp withdraw_controls(viewer_status, %Event{status: event_status, event_id: event_id})
       when viewer_status in @roster_statuses and event_status in @taking_withdrawal,
       do: [Map.put(control("Withdraw", @withdraw, event_id), :style, :danger)]

  defp withdraw_controls(_viewer_status, _event), do: []

  # Each button is tied to the event, so the click says which event it is
  # about.
  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end

  # A status as the server names it, in words: `interested` is
  # "Interested", `going` "Going".
  defp in_words(status), do: status |> String.replace("_", " ") |> String.capitalize()
end
