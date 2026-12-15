defmodule Bot.Discord.Domain.StatusCard do
  @moduledoc """
  The status card: the first message of an event post, public, edited in
  place, and the post's title and tag, all drawn from the event as the
  server says it, so a redraw converges on its current state.

  In this version the card shows the event's title, its description, when
  it takes place in its own time zone and in each viewer's (Discord
  timestamp markup), how long it lasts (or, while the event picks a date,
  its current date poll in their place: its date options, each in the
  poll's zone and the viewer's with its tally ("5 yes · 2 if needed"), the
  leading one marked, or the tied ones, its deadline, and that the
  leading date is chosen automatically at it when the poll says so, or
  that it is closed
  and the organizers pick the date, its tally then final, and its
  duration), where it takes place (or
  that no place is set yet), how many participants are Going, then how many are
  Interested, then how many are Declined, as the server's participation
  counts give them (every participant, so they can briefly disagree with
  the Overview tab's counts, taken from the roster), and its organizers.
  The Going count is the attendees, the headcount while plus-ones do not
  exist; the Declined count holds those who answered Can't make it,
  whether or not they were on the roster before. It never shows money.
  Open tasks come with tasks. A cancelled event's card leads its
  description with the line "Cancelled: this event is off.", a done
  event's with "Done: this event took place.", and a frozen event's (the
  bot holds back its domain events behind a failed critical handler) with
  the line saying its updates are paused while a problem is fixed and
  nothing anyone does is lost, the whole cut to what Discord takes.
  Discord refuses an embed whose texts add up to more than 6000
  characters, which a description at its longest beside a place and
  organizers at a field's longest would pass, so the description gives
  way: it is cut to the room the other parts leave. Its buttons so far
  are Interested, then Can't make it, then Details, which opens the
  clicker's personal event view, on every status the post is drawn for
  but Cancelled and Done, since the server says whether the event still
  takes either answer; a cancelled or done event takes none, so its card
  offers Details alone. A scheduled event's card also offers Going,
  between Interested and Can't make it, both drawn with the number of its
  date (`confirm_attendance:<event_id>:<schedule_event_version>`), when
  the server gives one, so a click on a card drawn for a date the event
  no longer has records nothing: Going is open once the date is
  fixed for good, so a card of an event gauging interest, picking a date
  or past Scheduled does not offer it, and the server refuses a click on
  a card drawn before the event moved on. The card of an event picking a
  date with its date poll open also offers Vote, between Can't make it and
  Details, which opens the clicker's Dates tab (`open_dates_tab:<event_id>`);
  once the poll is closed or the event no longer picks a date there is
  nothing to vote on, so the card has no Vote, and a click on one drawn
  before opens the Dates tab, which says where the poll stands. Each other
  control comes with the feature that adds it, since a button with no handler
  would answer that it no longer works.

  Its footer is the post marker, `Event ID <event_id>`, which says which
  event the post is about: the bot holds no state, so it finds a post it
  created but could not record by that marker.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.TallyText

  @typedoc "A button under the card: its label and the ID it carries."
  @type control :: %{label: String.t(), button_id: ButtonId.t()}

  @typedoc """
  The card as an embed's parts, title, description, fields and footer,
  and the buttons under it.
  """
  @type t :: %{
          title: String.t(),
          description: String.t(),
          fields: [EventCard.field()],
          footer: String.t(),
          controls: [control(), ...]
        }

  # Never renamed: the posts already drawn carry it (see the README's
  # "Buttons").
  @declare_interest "declare_interest"
  @confirm_attendance "confirm_attendance"
  @decline_participation "decline_participation"
  @open_event_view "open_event_view"
  @open_dates_tab "open_dates_tab"

  # Discord takes a post's name of at most 100 characters, counted as
  # Unicode code points.
  @max_post_title 100

  @doc "The action of the Interested button, tied to the event. Never renamed."
  @spec declare_interest_action() :: String.t()
  def declare_interest_action, do: @declare_interest

  @doc """
  The action of the Going button, tied to the event, which confirms the
  clicker's attendance. Never renamed.
  """
  @spec confirm_attendance_action() :: String.t()
  def confirm_attendance_action, do: @confirm_attendance

  @doc """
  The action of the Can't make it button, tied to the event, which
  declines the clicker's participation. Never renamed.
  """
  @spec decline_participation_action() :: String.t()
  def decline_participation_action, do: @decline_participation

  @doc """
  The action of the Details button, tied to the event, which opens the
  clicker's personal event view. Never renamed.
  """
  @spec open_event_view_action() :: String.t()
  def open_event_view_action, do: @open_event_view

  @doc """
  The action of the Vote button, tied to the event, which opens the
  clicker's Dates tab in a private reply, where the Overview tab's Dates
  (`Bot.Discord.Domain.DatesTab.open_action/0`) draws it in that tab's
  place. Never renamed.
  """
  @spec open_dates_tab_action() :: String.t()
  def open_dates_tab_action, do: @open_dates_tab

  @doc """
  The Vote button of the event `event_id`, as the status card draws it, for
  the bump (`Bot.Discord.Domain.PollBump`) to offer it too.
  """
  @spec vote_control(String.t()) :: control()
  def vote_control(event_id), do: control("Vote", @open_dates_tab, event_id)

  @doc "The status card of `event`, as the server says it is now."
  @spec card(Event.t()) :: t()
  def card(%Event{} = event) do
    title = EventCard.title(event.title)
    footer = post_marker(event.event_id)

    fields =
      date_fields(event) ++
        [
          EventCard.field("Where", EventCard.place(event.place)),
          EventCard.field("Going", Integer.to_string(event.going_count)),
          EventCard.field("Interested", Integer.to_string(event.interested_count)),
          EventCard.field("Declined", Integer.to_string(event.declined_count)),
          EventCard.field("Organizers", organizers(event.organizers))
        ]

    room =
      EventCard.description_room([title, footer | Enum.flat_map(fields, &[&1.name, &1.value])])

    %{
      title: title,
      description: event |> description() |> DiscordText.cut(room),
      fields: fields,
      footer: footer,
      controls: controls(event)
    }
  end

  # A cancelled event takes no more answers, nor a done one (the server
  # refuses them); Details still shows what it was.
  defp controls(%Event{status: status, event_id: event_id}) when status in ["cancelled", "done"],
    do: [control("Details", @open_event_view, event_id)]

  # Going is offered once the date is fixed for good, while the event is
  # scheduled, between Interested and Can't make it. Both answer the date
  # the card shows, so they carry its number when the server gives one.
  defp controls(%Event{status: "scheduled", event_id: event_id} = event),
    do: [
      control("Interested", @declare_interest, event_id),
      dated_control("Going", @confirm_attendance, event_id, event.schedule_event_version),
      dated_control(
        "Can't make it",
        @decline_participation,
        event_id,
        event.schedule_event_version
      ),
      control("Details", @open_event_view, event_id)
    ]

  # Vote is offered while the poll takes votes: the event picks a date and
  # its date poll is open.
  defp controls(%Event{status: "picking_a_date", date_poll: %DatePoll{} = poll} = event) do
    if DatePoll.open?(poll),
      do: undated_controls(event.event_id, [vote_control(event.event_id)]),
      else: undated_controls(event.event_id, [])
  end

  defp controls(%Event{event_id: event_id}), do: undated_controls(event_id, [])

  # The controls of an event with no fixed date, `votes` before Details.
  defp undated_controls(event_id, votes) do
    [
      control("Interested", @declare_interest, event_id),
      control("Can't make it", @decline_participation, event_id)
    ] ++ votes ++ [control("Details", @open_event_view, event_id)]
  end

  @doc """
  The name of the tag the event's post carries, the status's tag as the
  forum lock spells it, or `:none` while the event is Took place, which
  the design gives no tag (an open point): the post then keeps the tag it
  has. A draft has no post.
  """
  @spec tag(Event.t()) :: {:ok, String.t()} | :none
  def tag(%Event{status: status}), do: ForumLock.status_tag(status)

  @doc """
  The post marker of the event `event_id`, the status card's footer, by
  which the bot recognises the event's post.
  """
  @spec post_marker(String.t()) :: String.t()
  def post_marker(event_id), do: "Event ID " <> event_id

  # The lines that lead the description: that a cancelled event is off,
  # or a done one over, then that a frozen event's updates are paused.
  defp description(%Event{description: description} = event) do
    case cancelled_lines(event) ++ EventCard.paused_lines(event) do
      [] -> EventCard.description(description)
      lines -> EventCard.description(Enum.join(lines, "\n\n"), description)
    end
  end

  defp cancelled_lines(%Event{status: "cancelled"}), do: ["Cancelled: this event is off."]
  defp cancelled_lines(%Event{status: "done"}), do: ["Done: this event took place."]
  defp cancelled_lines(%Event{}), do: []

  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end

  @doc """
  The button `label` of the action `action`, tied to the event `event_id`
  and drawn for the date numbered `schedule_event_version`, or, with nil,
  for none (an event scheduled before the server numbered its date): its
  handler sends the number back, so a click on a button drawn for a date
  the event no longer has records nothing.
  """
  @spec dated_control(String.t(), String.t(), String.t(), pos_integer() | nil) :: control()
  def dated_control(label, action, event_id, nil = _schedule_event_version),
    do: control(label, action, event_id)

  def dated_control(label, action, event_id, schedule_event_version) do
    {:ok, button_id} = ButtonId.new(action, event_id, schedule_event_version)
    %{label: label, button_id: button_id}
  end

  # An event picking a date has no schedule: its card shows its date poll
  # in the date's place, each date option with its tally, which the setup
  # card leaves to the answer to Pick date, and the Overview tab to the
  # Dates tab. An event with neither has no date yet.
  defp date_fields(%Event{schedule: nil, date_poll: %DatePoll{} = poll}) do
    EventCard.poll_fields(poll, &TallyText.after_start(&1, poll.leader))
  end

  defp date_fields(%Event{} = event) do
    case EventCard.date_fields(event) do
      [] -> [EventCard.field("When", "No date yet.")]
      fields -> fields
    end
  end

  # The server leaves out an organizer whose Person is gone, so it can name
  # none, and Discord refuses a field with an empty value.
  defp organizers([]), do: "None known."

  defp organizers(organizers) do
    organizers
    |> Enum.map(fn %EventOrganizer{} = organizer ->
      EventCard.person(organizer.discord_user_id, organizer.display_name)
    end)
    |> EventCard.names_that_fit()
  end

  @doc """
  The title of the event's post: the event's title, cut to the 100
  characters (Unicode code points) Discord takes in a post's name. The
  server caps a title at 100 graphemes, which can be more characters; the
  cut keeps whole graphemes, then drops the whitespace it may leave at the
  end, which Discord would trim from the name it stores. When not even
  the first grapheme fits (a letter with over 100 combining marks), the
  title is cut at 100 characters instead, splitting that grapheme, since
  Discord refuses an empty name; the server trims a title, so its first
  character is never whitespace and that cut is never empty. The bot both
  creates the post with it and recognises its post by it, so one function
  writes it.
  """
  @spec post_title(Event.t()) :: String.t()
  def post_title(%Event{title: title}) do
    case title |> DiscordText.whole_graphemes(@max_post_title) |> String.trim_trailing() do
      "" -> title |> DiscordText.characters(@max_post_title) |> String.trim_trailing()
      cut -> cut
    end
  end
end
