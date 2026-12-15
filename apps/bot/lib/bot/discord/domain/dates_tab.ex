defmodule Bot.Discord.Domain.DatesTab do
  @moduledoc """
  The Dates tab of the personal event view: the event's current date
  poll as one Person sees it, privately, drawn in place of the Overview
  tab by its Dates button, and redrawn in place by its own Refresh.

  It shows each date option of the poll, earliest first, on the wall
  clock of the poll's zone and in the viewer's, with its tally ("3 yes ·
  1 if needed", the if needed part left out at 0, "nobody yet" at 0
  both), the leading option marked (or the tied ones), and the viewer's
  own answer; then the deadline to vote by, or that the poll is closed
  and why no vote counts any more (the organizers pick the date, the date
  is set, or the event is cancelled), the duration, and whether the viewer
  voted. An event with no poll says that none was opened.

  While the poll takes votes (open, its event picking a date), a
  multi-select dropdown (`vote_on_dates:<event_id>`) lists the date
  options, prefilled with the viewer's yes answers: a date option
  selected is yes, one not selected no, and none selected is no to every
  option, which counts as having voted. "If needed" is given in the web
  grid, which does not exist yet, so the tab links to nothing. Under it,
  Overview (`show_overview_tab:<event_id>`) draws the Overview tab in its
  place, and Refresh (`refresh_dates_tab:<event_id>`) reads the poll
  again.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventTime

  # Never renamed: the tabs already shown carry them (see the README's
  # "Buttons").
  @vote "vote_on_dates"
  @overview "show_overview_tab"
  @refresh "refresh_dates_tab"
  @open "show_dates_tab"

  @typedoc "A button under the tab: its label and the ID it carries."
  @type control :: %{label: String.t(), button_id: ButtonId.t()}

  @typedoc """
  One option of the dropdown: its label, the date option's start on the
  poll's wall clock, its description, the zone and the tally, its value,
  the date option's ID, and whether it is selected when drawn: the
  viewer's yes answers.
  """
  @type picker_option :: %{
          label: String.t(),
          description: String.t(),
          value: String.t(),
          default: boolean()
        }

  @typedoc "The dropdown the viewer votes from: its ID, placeholder, options and how many may be picked."
  @type picker :: %{
          button_id: ButtonId.t(),
          placeholder: String.t(),
          max_values: pos_integer(),
          options: [picker_option(), ...]
        }

  @typedoc """
  The tab as an embed's parts (title, fields and footer), the dropdown
  under it while the poll takes votes, and its buttons, in order.
  """
  @type t :: %{
          title: String.t(),
          fields: [EventCard.field()],
          footer: String.t(),
          picker: picker() | nil,
          controls: [control(), ...]
        }

  @doc """
  The action of the Overview tab's Dates button, tied to the event, which
  draws this tab in its place. Never renamed.
  """
  @spec open_action() :: String.t()
  def open_action, do: @open

  @doc """
  The action of the tab's dropdown, tied to the event, whose submission
  casts the viewer's ballot. Never renamed.
  """
  @spec vote_action() :: String.t()
  def vote_action, do: @vote

  @doc """
  The action of the tab's Overview button, tied to the event, which draws
  the Overview tab in its place. Never renamed.
  """
  @spec overview_action() :: String.t()
  def overview_action, do: @overview

  @doc """
  The action of the tab's Refresh button, tied to the event, which reads
  the poll again and redraws the tab in place. Never renamed.
  """
  @spec refresh_action() :: String.t()
  def refresh_action, do: @refresh

  # Discord refuses an embed over 6000 characters. Worst case here: the
  # title 256, 25 date option lines of about 110 characters (41 for the
  # start on the wall clock, 18 for the viewer's markup, 30 for the
  # tally and the mark, 20 for the viewer's answer), about 2,750 over
  # three fields, the deadline about 150, the duration 40, the vote 130,
  # field names about 90 and the footer 5: about 3,400 in all.
  @doc """
  The Dates tab of `event` and `poll`, its current date poll as the
  viewer reads it, nil when none was ever opened on it.
  """
  @spec card(Event.t(), DatePoll.t() | nil) :: t()
  def card(%Event{} = event, nil) do
    %{
      title: EventCard.title(event.title),
      fields: [EventCard.field("Date poll", "No date poll was opened for this event.")],
      footer: "Dates",
      picker: nil,
      controls: controls(event.event_id)
    }
  end

  def card(%Event{} = event, %DatePoll{} = poll) do
    voting? = takes_votes?(event, poll)

    %{
      title: EventCard.title(event.title),
      fields:
        EventCard.poll_fields(
          taken_as(poll, voting?),
          &(" · " <> tally(&1) <> mark(poll.leader, &1.option_id) <> answer(poll, &1)),
          closed(event)
        ) ++ [EventCard.field("Your vote", your_vote(poll.own_answers, voting?))],
      footer: "Dates",
      picker: if(voting?, do: picker(event.event_id, poll)),
      controls: controls(event.event_id)
    }
  end

  @doc """
  What the member is told, privately, when there is no event they may
  see: it was deleted, or they may not see it.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available."

  @doc """
  What the member is told, privately, when the tab could not be drawn
  (`:open` for the Overview tab's Dates, `:refresh` for the tab's
  Refresh) and the tab they clicked on was left as it was: the server
  could not be reached or failed, or could not say who acts
  (`:unavailable`), refused (`:rejected`), or the bot failed
  (`:crashed`). Clicking again is safe, since it only reads.
  """
  @spec not_drawn(:open | :refresh, :unavailable | :rejected | :crashed) :: String.t()
  def not_drawn(action, :unavailable),
    do: "#{could_not(action)}: the server could not be reached or failed. Try again in a moment."

  def not_drawn(action, :rejected),
    do: "#{could_not(action)}: the server refused. Ask whoever runs the bot, whose log says why."

  def not_drawn(action, :crashed),
    do:
      "#{could_not(action)}: something went wrong in the bot. Try again, and if it happens " <>
        "again, ask whoever runs the bot."

  defp could_not(:open), do: "Could not show the Dates tab"
  defp could_not(:refresh), do: "Could not refresh this tab"

  # The poll takes votes only while it is open and its event picks a
  # date: once a date is set, the server refuses a vote however the poll
  # was left.
  defp takes_votes?(%Event{status: "picking_a_date"}, %DatePoll{} = poll),
    do: DatePoll.open?(poll)

  defp takes_votes?(%Event{}, %DatePoll{}), do: false

  # A poll that takes no vote is shown closed, whatever it says.
  defp taken_as(poll, true = _voting?), do: poll
  defp taken_as(poll, false = _voting?), do: %{poll | status: "closed"}

  defp closed(%Event{status: "picking_a_date"}), do: "Closed: the organizers pick the date."
  defp closed(%Event{status: "cancelled"}), do: "Closed: the event is cancelled."
  defp closed(%Event{}), do: "Closed: the date is set. The Overview tab shows it."

  # The tally of a date option: its yes, then its if needed, each left
  # out at 0.
  defp tally(option) do
    case {option.yes_count, option.if_needed_count} do
      {0, 0} -> "nobody yet"
      {yes, 0} -> "#{yes} yes"
      {0, if_needed} -> "#{if_needed} if needed"
      {yes, if_needed} -> "#{yes} yes · #{if_needed} if needed"
    end
  end

  defp mark({:clear_leader, option_id}, option_id), do: " · leads"

  defp mark({:tie, option_ids}, option_id),
    do: if(option_id in option_ids, do: " · tied", else: "")

  defp mark(_leader, _option_id), do: ""

  defp answer(%DatePoll{own_answers: nil}, _option), do: ""

  defp answer(%DatePoll{own_answers: answers}, option),
    do: " · you: " <> in_words(Map.get(answers, option.option_id, :no))

  defp in_words(:yes), do: "yes"
  defp in_words(:if_needed), do: "if needed"
  defp in_words(:no), do: "no"

  defp your_vote(nil, true = _voting?),
    do:
      "You have not voted yet. Pick every date you can make in the list below, then close " <>
        "it. Picking none says you can make none."

  defp your_vote(_answers, true = _voting?),
    do: "You voted. Pick every date you can make in the list below, then close it, to change it."

  defp your_vote(nil, false = _voting?), do: "You did not vote."
  defp your_vote(_answers, false = _voting?), do: "You voted."

  # Discord's select menu: at most 25 options, which a poll never passes,
  # a label and a description of at most 100 characters each, which a
  # start and a tally never reach. Any number of them may be picked, none
  # included.
  defp picker(event_id, %DatePoll{} = poll) do
    {zone_label, starts} =
      EventTime.local_moments(Enum.map(poll.options, & &1.starts_at), poll.time_zone)

    {:ok, button_id} = ButtonId.new(@vote, event_id)

    %{
      button_id: button_id,
      placeholder: "Pick every date you can make",
      max_values: length(poll.options),
      options:
        for {start, option} <- Enum.zip(starts, poll.options) do
          %{
            label: start,
            description: zone_label <> " · " <> tally(option),
            value: option.option_id,
            default: yes?(poll.own_answers, option.option_id)
          }
        end
    }
  end

  defp yes?(nil, _option_id), do: false
  defp yes?(answers, option_id), do: Map.get(answers, option_id) == :yes

  defp controls(event_id),
    do: [control("Overview", @overview, event_id), control("Refresh", @refresh, event_id)]

  # Each button is tied to the event, so the click says which event it is
  # about.
  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end
end
