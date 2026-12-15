defmodule Bot.Discord.Domain.EventCard do
  @moduledoc """
  What the setup card and the status card both write of an event, written
  once so the two cannot drift: its description, or a line saying it has
  none, where it takes place, as the Overview tab writes it too, and when
  it takes place, in its own time zone and in each
  viewer's (Discord timestamp markup), and how long it lasts, marked
  tentative for a call for interest; and how a field lists people, so
  that it stays within Discord's limits.

  A date is marked tentative as the server says it is
  (`EventSchedule`'s `tentative`): a call for interest's, until one of its
  organizers sets the date or auto-accept chooses it, which fixes it for
  good, whatever the event's status since, a cancelled one included.
  """

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

  @typedoc "A field of a card: its name and its value, which may hold markup."
  @type field :: %{name: String.t(), value: String.t()}

  # Discord's limits on an embed's title, its description and a field's
  # value.
  @max_title 256
  @max_description 4096
  @max_field_value 1024

  # Discord's limit on an embed's title, description, field names and
  # values, and footer, all counted together.
  @max_embed 6000

  @doc """
  The card's title: the event's, cut to the 256 characters Discord takes
  in an embed's title; the server's 100 graphemes can be more.
  """
  @spec title(String.t()) :: String.t()
  def title(title), do: DiscordText.cut(title, @max_title)

  @doc """
  The card's description: the event's, or a line saying it has none,
  since Discord refuses an embed whose description is empty and trims one
  that is only whitespace to nothing. The server caps a description at
  4000 graphemes, which can be more than the 4096 characters Discord
  takes, so it is cut to that (`Bot.Discord.Domain.DiscordText.cut/2`).
  """
  @spec description(String.t()) :: String.t()
  def description(description) do
    if String.trim(description) == "",
      do: "No description yet.",
      else: DiscordText.cut(description, @max_description)
  end

  # What both cards say of a frozen event, in their tone: its organizers
  # need not act, and lose nothing.
  @paused "Updates to this event are paused while a problem is fixed. Nothing you do is lost."

  @doc """
  The line both cards lead their description with while `event` is
  frozen (the bot holds back its domain events behind a failed critical
  handler), or none: its updates are paused while a problem is fixed, and
  nothing anyone does is lost.
  """
  @spec paused_lines(Event.t()) :: [String.t()]
  def paused_lines(%Event{frozen: true}), do: [@paused]
  def paused_lines(%Event{}), do: []

  @doc """
  The card's description led by `line`, a paragraph of its own: the
  whole cut to the 4096 characters Discord takes, so the event's
  description, or the line saying it has none, gives way to `line`.
  """
  @spec description(String.t(), String.t()) :: String.t()
  def description(line, description),
    do: DiscordText.cut(line <> "\n\n" <> description(description), @max_description)

  @doc """
  Where the event takes place, as a card's field shows it: the place as
  its organizers wrote it, or a line saying none is set yet. The server
  keeps no blank place, but Discord refuses a field whose value is empty
  once trimmed, so a blank one is shown as none too. The server caps a
  place at 1024 graphemes, which can be more than a field's 1024
  characters: `field/2` cuts it to them.
  """
  @spec place(String.t() | nil) :: String.t()
  def place(place) do
    if is_nil(place) or String.trim(place) == "", do: "No place set yet.", else: place
  end

  @doc """
  How many characters an embed's description has room for beside
  `parts`, the embed's other texts (its title, field names and values,
  and footer): Discord refuses an embed whose texts add up to more than
  6000 characters. It is at most the 4096 characters Discord takes in a
  description, and at least one, for the ellipsis of a description cut
  to nothing, which no card's bounded parts come near.
  """
  @spec description_room([String.t()]) :: pos_integer()
  def description_room(parts) do
    left = @max_embed - DiscordText.character_count(Enum.join(parts))
    max(min(@max_description, left), 1)
  end

  @doc "Whether `value` fits whole in a field: Discord takes 1024 characters."
  @spec fits_in_field?(String.t()) :: boolean()
  def fits_in_field?(value), do: DiscordText.character_count(value) <= @max_field_value

  @doc """
  How a card names a Person: a mention of their Discord account, which
  shows the member and, inside an embed, notifies nobody; or, for a
  Person with no Discord account (a web-only Person), who has nothing to
  mention, their display name.
  """
  @spec person(String.t() | nil, String.t()) :: String.t()
  def person(nil = _discord_user_id, display_name), do: display_name
  def person(discord_user_id, _display_name), do: "<@#{discord_user_id}>"

  @doc """
  The value of a field listing `names` (mentions or display names), comma
  separated: all of them when they fit whole in a field, else those that
  fit whole, then how many more there are. Cut in the middle, a mention
  would show as broken markup, so a name is never cut. `names` is not
  empty: Discord refuses a field with an empty value.
  """
  @spec names_that_fit([String.t(), ...]) :: String.t()
  def names_that_fit([_name | _more] = names) do
    all = Enum.join(names, ", ")

    if fits_in_field?(all),
      do: all,
      else: first_that_fit(names, length(names))
  end

  # The longest start of `names` that fits in a field with how many more
  # there are after it.
  defp first_that_fit(names, total) do
    names
    |> Enum.reduce_while([], fn name, shown ->
      more = [name | shown]

      if fits_in_field?(listed(Enum.reverse(more), total)),
        do: {:cont, more},
        else: {:halt, shown}
    end)
    |> Enum.reverse()
    |> listed(total)
  end

  # `shown` of `total` names, then how many more there are.
  defp listed(shown, total) do
    more = total - length(shown)
    Enum.join(shown, ", ") <> " and #{more} more"
  end

  @doc """
  A field of a card named `name`, its value cut to the 1024 characters
  Discord takes in a field's value.
  """
  @spec field(String.t(), String.t()) :: field()
  def field(name, value), do: %{name: name, value: DiscordText.cut(value, @max_field_value)}

  @doc """
  The `When` and `Duration` fields of an event's `schedule`: the start and
  end in the event's zone, the start in each viewer's, and the duration. A
  tentative date (a call for interest's, until its date is set) has its
  fields named `When (tentative)` and `Duration (tentative)`. An event
  with no start has neither, and each card says so its own way.
  """
  @spec schedule_fields(EventSchedule.t()) :: [field()]
  def schedule_fields(%EventSchedule{} = schedule) do
    [
      field(
        "When" <> marking(schedule),
        EventTime.local_span(schedule) <>
          "\nIn your time zone: " <> EventTime.start_for_viewer(schedule)
      ),
      field(
        "Duration" <> marking(schedule),
        EventTime.duration(schedule.duration_minutes)
      )
    ]
  end

  @doc """
  The fields a card shows of `event`'s date: its schedule's
  (`schedule_fields/1`), or, while it picks a date and so has none, its
  current date poll's (`poll_fields/1`). An event with neither has none,
  and each card says so its own way.
  """
  @spec date_fields(Event.t()) :: [field()]
  def date_fields(%Event{schedule: %EventSchedule{} = schedule}), do: schedule_fields(schedule)
  def date_fields(%Event{date_poll: %DatePoll{} = poll}), do: poll_fields(poll)
  def date_fields(%Event{}), do: []

  @doc """
  The fields of the date poll `poll`, shown where a card shows a date:
  its date options, a line each, earliest first, on the wall clock of the
  poll's zone and then in each viewer's (Discord timestamp markup); its
  deadline, `Vote by`, in the poll's zone and the viewer's, while it is
  open, with, when its clear leader is auto-accepted, that the leading
  date is chosen then, or, once it is closed, that it is and that the
  organizers pick the date; and the duration its date options share.

  A poll holds up to 25 date options, whose lines can pass the 1024
  characters of a field: they then go on in further fields, a line never
  cut, since markup cut in the middle shows broken.

  `after_start`, given each date option, says what its line shows after its
  start: nothing by default; the status card shows its tally there, and
  the Dates tab its tally and the viewer's answer. `closed` is what a closed
  poll says in the deadline's place.
  """
  @spec poll_fields(DatePoll.t(), (DatePoll.option() -> String.t()), String.t()) :: [field()]
  def poll_fields(
        %DatePoll{} = poll,
        after_start \\ fn _option -> "" end,
        closed \\ "Closed: the organizers pick the date."
      ) do
    {zone_label, [deadline | starts]} =
      EventTime.local_moments(
        [poll.deadline_at | Enum.map(poll.options, & &1.starts_at)],
        poll.time_zone
      )

    lines =
      starts
      |> Enum.zip(poll.options)
      |> Enum.map(fn {start, option} ->
        start <> " · " <> EventTime.moment_for_viewer(option.starts_at) <> after_start.(option)
      end)

    option_fields(lines, "Date options (#{zone_label}, then your time zone)") ++
      [poll_state_field(poll, deadline, zone_label, closed)] ++
      auto_accept_fields(poll) ++
      [field("Duration", EventTime.duration(poll.duration_minutes))]
  end

  defp auto_accept_fields(%DatePoll{status: "open", auto_accept: true}) do
    [
      field(
        "At the deadline",
        "The leading date is chosen automatically. On a tie, or if nobody is available, " <>
          "the organizers pick the date."
      )
    ]
  end

  defp auto_accept_fields(%DatePoll{}), do: []

  defp poll_state_field(%DatePoll{status: "open"} = poll, deadline, zone_label, _closed),
    do: vote_by(poll, deadline, zone_label)

  defp poll_state_field(%DatePoll{}, _deadline, _zone_label, closed),
    do: field("Date poll", closed)

  @doc """
  The field `Vote by` of the open date poll `poll`, on its own: its
  deadline, in the poll's zone and the viewer's, as `poll_fields/3` shows
  it.
  """
  @spec deadline_field(DatePoll.t()) :: field()
  def deadline_field(%DatePoll{} = poll) do
    {zone_label, [deadline]} = EventTime.local_moments([poll.deadline_at], poll.time_zone)
    vote_by(poll, deadline, zone_label)
  end

  defp vote_by(poll, deadline, zone_label) do
    field(
      "Vote by",
      deadline <>
        ", " <>
        zone_label <> "\nIn your time zone: " <> EventTime.instant_for_viewer(poll.deadline_at)
    )
  end

  # The lines as fields, each holding the lines that fit whole in it: the
  # first named `name`, those after it saying they go on.
  defp option_fields(lines, name) do
    lines
    |> Enum.chunk_while(
      [],
      fn line, held ->
        if fits_in_field?(Enum.join([line | held], "\n")),
          do: {:cont, [line | held]},
          else: {:cont, Enum.reverse(held), [line]}
      end,
      fn held -> {:cont, Enum.reverse(held), []} end
    )
    |> Enum.with_index()
    |> Enum.map(fn
      {held, 0} -> field(name, Enum.join(held, "\n"))
      {held, _index} -> field("More date options", Enum.join(held, "\n"))
    end)
  end

  @doc """
  What follows the date of `schedule` wherever it is shown: ` (tentative)`
  for a tentative date, as the server says it is (a call for interest's,
  until its date is set), nothing for a fixed one.
  """
  @spec marking(EventSchedule.t()) :: String.t()
  def marking(%EventSchedule{tentative: true}), do: " (tentative)"
  def marking(%EventSchedule{tentative: false}), do: ""
end
