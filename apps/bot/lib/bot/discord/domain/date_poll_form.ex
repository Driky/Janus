defmodule Bot.Discord.Domain.DatePollForm do
  @moduledoc """
  The Open date poll form, which the setup card's Open date poll button
  opens under the custom ID `open_date_poll:<event_id>`, tied to the event
  the date poll is opened on. It has five fields: the date options, one
  start a line on the wall clock of an IANA time zone; the duration and
  the time zone they share; the poll deadline, on the same wall clock;
  and Poll settings, a checkbox group of two boxes, Bump every day and
  Auto-accept the clear leader, both unchecked. It is the bot's first form
  with a field that is no text, so it has its own shape (`t:t/0`), each
  field wrapped in a label when it is drawn
  (`Bot.Discord.Infrastructure.DatePollModal`).

  This module holds its fields, how the bot reads what was typed and
  picked in them, and what a member is told when the poll was not opened.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.SetupCard

  # Never renamed: a form a member has open carries it, and Discord hands
  # it back with the submission (see the README's "Buttons"). A form's
  # actions are routed apart from a button's, so it shares the name of the
  # button that opens it.
  @action "open_date_poll"

  # The action of the Try again button under a refused submission, which
  # opens the form with what the refusal shows was entered. Never renamed
  # once a refusal carrying it has been posted.
  @again_action "open_date_poll_again"

  # The boxes of Poll settings, in the form's order: the value of each,
  # which Discord hands back among those picked when it is checked, and its
  # label. A value is never renamed, as the action, nor a label while a
  # refusal that shows it may still be tried again from.
  @bump_every_day "bump_every_day"
  @auto_accept "auto_accept"
  @boxes [
    {@bump_every_day, "Bump every day"},
    {@auto_accept, "Auto-accept the clear leader"}
  ]

  # The label of each field typed in, by its ID, in the form's order: the
  # form's, and the name of the field under a refusal that shows what was
  # entered in it.
  @text_ids ["options", "duration", "time_zone", "deadline"]
  @labels %{
    "options" => "Options",
    "duration" => "Duration",
    "time_zone" => "Time zone",
    "deadline" => "Deadline"
  }
  @settings_label "Poll settings"

  # 25 starts of 16 characters, a line each, with room for spaces and
  # empty lines; under the 1024 characters of an embed field's value,
  # which shows it under a refusal inside a code fence.
  @options_max_length 1000

  # What opens and closes the code fence a field's text is shown in.
  @fence_open "```\n"
  @fence_close "\n```"

  @doc "The action of the Open date poll form, tied to the event. Never renamed."
  @spec action() :: String.t()
  def action, do: @action

  @doc """
  The action of the Try again button under a refused submission, tied to
  the event. Never renamed.
  """
  @spec again_action() :: String.t()
  def again_action, do: @again_action

  @typedoc """
  A field typed in: its ID, its label and the hint under it, a one-line
  (`:short`) or several-line (`:paragraph`) input, its bounds in
  characters, an example shown while it is empty, and what it is
  prefilled with, if anything. Every one is required.
  """
  @type text_field :: %{
          kind: :text,
          id: String.t(),
          label: String.t(),
          description: String.t(),
          style: :short | :paragraph,
          min_length: non_neg_integer(),
          max_length: pos_integer(),
          placeholder: String.t(),
          value: String.t() | nil
        }

  @typedoc """
  A group of checkboxes, none of which has to be checked: its ID, its
  label and the hint under it, and its boxes, each with the value Discord
  hands back when it is checked, its label and whether it opens checked.
  """
  @type checkbox_group :: %{
          kind: :checkboxes,
          id: String.t(),
          label: String.t(),
          description: String.t(),
          boxes: [%{value: String.t(), label: String.t(), checked?: boolean()}, ...]
        }

  @typedoc "The form: its custom ID, in the format of a button's, its title and its five fields."
  @type t :: %{
          form_id: ButtonId.t(),
          title: String.t(),
          fields: [text_field() | checkbox_group(), ...]
        }

  @doc """
  What the form is prefilled with for an event whose current date poll is
  `poll` and whose schedule is `schedule`, its tentative date, nil for
  none: the duration and time zone of its poll, closed with no date
  chosen, which the new one replaces, the date options left to type, the
  old ones having settled nothing; or, for an event on which no poll was
  ever opened (`:no_poll`), what the Set date form is prefilled with
  (`Bot.Discord.Domain.DateForm.prefill/2`), `suggested_zone` being the
  zone the server suggests for the member, nil for none.

  When the bot could not read whether there is a poll (`:unknown`), an
  event with a tentative date has none, so that date prefills the form. One
  with none may have a poll in another zone than the one suggested, which
  would pass for the poll's: nothing is prefilled then.
  """
  @spec prefill(
          DatePoll.t() | :no_poll | :unknown,
          EventSchedule.t() | nil,
          String.t() | nil
        ) :: DateForm.prefill()
  def prefill(%DatePoll{} = poll, _schedule, _suggested_zone),
    do: %{duration_minutes: poll.duration_minutes, time_zone: poll.time_zone}

  def prefill(:unknown, nil, _suggested_zone), do: %{}

  def prefill(_no_poll, schedule, suggested_zone),
    do: DateForm.prefill(schedule, suggested_zone)

  @doc """
  The form that opens a date poll on the event `event_id`, prefilled with
  `prefill` (`prefill/3`): its start as the first line of the date
  options, its duration and its time zone, each left empty when it has
  none.
  """
  @spec form(String.t(), DateForm.prefill()) :: t()
  def form(event_id, prefill) do
    [_start, duration, time_zone] = DraftEventForm.fixed_date_fields(prefill)

    build(event_id, %{
      "options" => Map.get(prefill, :start),
      "duration" => duration.value,
      "time_zone" => time_zone.value,
      "deadline" => nil,
      "settings" => []
    })
  end

  # The form with each text field holding `values`' text for its ID, nil
  # for none, and the boxes of Poll settings whose values it holds under
  # `settings` checked.
  defp build(event_id, values) do
    {:ok, form_id} = ButtonId.new(@action, event_id)
    [_start, duration, time_zone] = DraftEventForm.fixed_date_fields(%{})

    %{
      form_id: form_id,
      title: "Open date poll",
      fields: [
        %{
          kind: :text,
          id: "options",
          label: @labels["options"],
          description: "2 to 25 starts, one a line, as YYYY-MM-DD HH:MM on a 24-hour clock.",
          style: :paragraph,
          min_length: 16,
          max_length: @options_max_length,
          placeholder: "2027-03-14 19:30\n2027-03-20 14:00",
          value: values["options"]
        },
        text_field(
          %{duration | value: values["duration"]},
          @labels["duration"],
          "How long the event lasts, such as 2h30, 90m or 1d."
        ),
        text_field(
          %{time_zone | value: values["time_zone"]},
          @labels["time_zone"],
          "The IANA name of the zone of the options and the deadline, such as Europe/Paris."
        ),
        %{
          kind: :text,
          id: "deadline",
          label: @labels["deadline"],
          description: "When voting ends, as YYYY-MM-DD HH:MM, before the first option.",
          style: :short,
          min_length: 16,
          max_length: 20,
          placeholder: "2027-03-07 20:00",
          value: values["deadline"]
        },
        %{
          kind: :checkboxes,
          id: "settings",
          label: @settings_label,
          description:
            "Unchecked: a bump on each of its last 3 days only, and the organizers pick the date.",
          boxes:
            for {value, label} <- @boxes do
              %{value: value, label: label, checked?: value in values["settings"]}
            end
        }
      ]
    }
  end

  # The Set date form's field under a short label, what its own label
  # says in brackets moved to the hint under it.
  defp text_field(field, label, description) do
    %{
      kind: :text,
      id: field.id,
      label: label,
      description: description,
      style: field.style,
      min_length: field.min_length,
      max_length: field.max_length,
      placeholder: field.placeholder,
      value: field.value
    }
  end

  @typedoc """
  Why a submitted form states no date poll the bot can send: a line of
  the date options, counted from 1 among the lines that hold something,
  is no start it can read (`{:invalid_option, line}`); it cannot read the
  duration; the time zone is empty; or it cannot read the deadline.
  """
  @type read_error ::
          {:invalid_option, pos_integer()}
          | :invalid_duration
          | :missing_time_zone
          | :invalid_deadline

  @doc """
  The date poll a submitted form states: `typed` holds what was typed in
  its text fields, by their IDs, and `picked` the values of the boxes
  checked in its checkbox groups, by theirs. Or what keeps the bot from
  it, the first of: a date option, the duration, the time zone, the
  deadline.

  Each line of the date options that holds something is one option, read
  as the Set date form's start is, in the order typed; empty lines are
  skipped. How many there are, and whether they are ahead and distinct,
  is the server's to say. Each setting is on when its box is among
  those picked in Poll settings.
  """
  @spec read(%{String.t() => String.t()}, %{String.t() => [String.t()]}) ::
          {:ok, DatePoll.stated()} | {:error, read_error()}
  def read(typed, picked) do
    time_zone = typed |> Map.get("time_zone", "") |> String.trim()
    settings = Map.get(picked, "settings", [])

    with {:ok, options} <- read_options(Map.get(typed, "options", "")),
         {:ok, duration_minutes} <- DraftEventForm.parse_duration(Map.get(typed, "duration", "")),
         :ok <- given(time_zone),
         {:ok, deadline_at_local} <- read_deadline(Map.get(typed, "deadline", "")) do
      {:ok,
       %{
         options: options,
         duration_minutes: duration_minutes,
         time_zone: time_zone,
         deadline_at_local: deadline_at_local,
         bump_every_day: @bump_every_day in settings,
         auto_accept: @auto_accept in settings
       }}
    end
  end

  defp read_options(typed) do
    typed
    |> String.split(["\r\n", "\n", "\r"])
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {line, number}, {:ok, options} ->
      case DraftEventForm.parse_start(line) do
        {:ok, option} -> {:cont, {:ok, [option | options]}}
        {:error, :invalid_start} -> {:halt, {:error, {:invalid_option, number}}}
      end
    end)
    |> case do
      {:ok, options} -> {:ok, Enum.reverse(options)}
      {:error, read_error} -> {:error, read_error}
    end
  end

  defp given(""), do: {:error, :missing_time_zone}
  defp given(_time_zone), do: :ok

  defp read_deadline(typed) do
    with {:error, :invalid_start} <- DraftEventForm.parse_start(typed),
         do: {:error, :invalid_deadline}
  end

  @typedoc """
  Why a submitted form opened no date poll: what keeps the bot from
  reading it (`t:read_error/0`), why the server opened none
  (`t:Bot.Discord.Application.Server.open_date_poll_failure/0`), or a
  crash in the bot (`:crashed`).
  """
  @type failure ::
          read_error()
          | :not_found
          | :not_an_organizer
          | :not_published
          | :poll_already_open
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :unknown_time_zone
          | :refused_duration
          | {:refused_options, String.t()}
          | {:refused_option, non_neg_integer(), String.t()}
          | {:refused_deadline, String.t()}
          | :unavailable
          | :rejected
          | :crashed

  @prefix "Could not open the date poll: "

  # What another submission cannot put right: the event gone, not theirs
  # to change, or in a status that takes no poll. A refusal for one of
  # these offers no Try again and shows nothing entered.
  @final [
    :not_found,
    :not_an_organizer,
    :not_published,
    :poll_already_open,
    :already_scheduled,
    :already_took_place,
    :already_cancelled,
    :rejected
  ]

  @doc """
  What the member is told, privately, when no date poll was opened and
  the setup card left as it was: why, naming the field at fault, and what
  may fix it.
  """
  @spec failure(failure()) :: String.t()
  def failure({:invalid_option, line}),
    do:
      @prefix <>
        "Options, line #{line}: write each start as YYYY-MM-DD HH:MM on a 24-hour clock, " <>
        "such as 2027-03-14 19:30, one a line."

  def failure(:invalid_duration),
    do:
      @prefix <>
        "Duration: write it in days, hours and minutes, such as 2h30, 90m or 1d, from 1 " <>
        "minute to 30 days."

  def failure(:refused_duration),
    do: @prefix <> "Duration: the server refused it. Write one from 1 minute to 30 days."

  def failure(:missing_time_zone),
    do: @prefix <> "Time zone: write an IANA name, such as Europe/Paris."

  def failure(:unknown_time_zone),
    do:
      @prefix <>
        "Time zone: the server does not know that one. Use an IANA name, such as " <>
        "Europe/Paris or America/New_York."

  def failure(:invalid_deadline),
    do:
      @prefix <>
        "Deadline: write it as YYYY-MM-DD HH:MM on a 24-hour clock, such as 2027-03-07 20:00."

  def failure({:refused_options, why}), do: @prefix <> "Options: #{why}."

  # The server counts the date options from 0, a member the lines from 1.
  def failure({:refused_option, index, why}),
    do: @prefix <> "Options, line #{index + 1}: #{why}."

  def failure({:refused_deadline, why}),
    do:
      @prefix <>
        "Deadline: #{why}. The deadline must be in the future and before the first date option."

  def failure(:not_found), do: @prefix <> "this event is no longer available to you."

  def failure(:not_an_organizer),
    do: @prefix <> "only the event's organizers can open one."

  def failure(:not_published),
    do: @prefix <> "the event is a draft. Publish it as a call for interest first."

  def failure(:poll_already_open),
    do:
      @prefix <>
        "a date poll is already open on this event. Refresh the setup card and close it there " <>
        "first, if you want another one. " <> SetupCard.open_again()

  def failure(:already_scheduled),
    do: @prefix <> "the event is scheduled already, its date fixed."

  def failure(:already_took_place), do: @prefix <> "the event already took place."
  def failure(:already_cancelled), do: @prefix <> "the event is cancelled."

  def failure(:unavailable),
    do: @prefix <> "the server could not be reached or failed. Try again in a moment."

  def failure(:rejected),
    do: @prefix <> "the server refused. Ask whoever runs the bot, whose log says why."

  def failure(:crashed),
    do:
      @prefix <>
        "something went wrong in the bot. Try again, and if it happens again, ask whoever " <>
        "runs the bot."

  @doc """
  The buttons under what the member is told when no date poll was opened
  on the event `event_id` for `reason`: Try again, which clicks Open date
  poll again and so opens the form anew, for what another submission may
  put right (a field at fault, the server unreachable, a crash), and none
  for what it cannot (the event gone, not theirs to change, or in a
  status that takes no poll). Try again has its own action
  (`again_action/0`): it opens the form with what the refusal shows was
  entered (`entered/3`, `form_again/2`).
  """
  @spec failure_controls(failure(), String.t()) :: [
          %{label: String.t(), button_id: ButtonId.t()}
        ]
  def failure_controls(reason, event_id) do
    if reason in @final do
      []
    else
      {:ok, button_id} = ButtonId.new(@again_action, event_id)
      [%{label: "Try again", button_id: button_id}]
    end
  end

  @typedoc """
  What was entered in a submitted form, as a refusal shows it: a title,
  and a field for each text field that held something, named by its
  label, its text inside a code fence so it shows as typed, then Poll
  settings, a line a box, saying whether it was checked.
  """
  @type entered :: %{title: String.t(), fields: [%{name: String.t(), value: String.t()}, ...]}

  @doc """
  What was entered in a submitted form, `typed` and `picked` as `read/2`
  takes them, to show under what the member is told when no date poll was
  opened for `reason`, or nil for a reason that offers no Try again
  (`failure_controls/2`). Discord cannot open a form in answer to a form,
  and a button's custom ID cannot carry what the member typed, so the
  refusal, which only the member sees, shows it, and Try again reads it
  back from there (`form_again/2`). The bot keeps nothing.
  """
  @spec entered(failure(), %{String.t() => String.t()}, %{String.t() => [String.t()]}) ::
          entered() | nil
  def entered(reason, typed, picked) do
    if reason in @final do
      nil
    else
      texts =
        for id <- @text_ids,
            text = Map.get(typed, id, ""),
            String.trim(text) != "",
            do: %{name: @labels[id], value: @fence_open <> text <> @fence_close}

      settings = Map.get(picked, "settings", [])

      boxes =
        Enum.map_join(@boxes, "\n", fn {value, label} -> box_line(label, value in settings) end)

      %{title: "What you entered", fields: texts ++ [%{name: @settings_label, value: boxes}]}
    end
  end

  # What a refusal shows of a box, and Try again reads back.
  defp box_line(label, true), do: label <> ": checked"
  defp box_line(label, false), do: label <> ": unchecked"

  @doc """
  The form that opens a date poll on the event `event_id`, holding what a
  refusal shows was entered: `fields`, the fields of `entered/3` as
  Discord hands them back, each with its `name` and `value`. A field the
  refusal does not hold, or holds in a shape `entered/3` does not write,
  opens empty, and a box it does not show as checked opens unchecked.
  """
  @spec form_again(String.t(), [%{name: String.t(), value: String.t()}]) :: t()
  def form_again(event_id, fields) do
    shown = Map.new(fields, &{&1.name, &1.value})

    values =
      for id <- @text_ids, into: %{}, do: {id, shown |> Map.get(@labels[id]) |> unfenced()}

    lines = shown |> Map.get(@settings_label, "") |> String.split("\n")
    settings = for {value, label} <- @boxes, box_line(label, true) in lines, do: value

    build(event_id, Map.put(values, "settings", settings))
  end

  # The text a code fence of `entered/3` holds, nil for anything else.
  defp unfenced(@fence_open <> rest = value) when byte_size(value) > 8 do
    if String.ends_with?(rest, @fence_close),
      do: binary_part(rest, 0, byte_size(rest) - byte_size(@fence_close)),
      else: nil
  end

  defp unfenced(_other), do: nil

  @doc """
  What the member is told, privately, when the date poll was opened but
  the setup card could not be drawn again, the event not read again or
  the card not drawn: the poll is open, and Refresh shows it, so they
  need not open it again.
  """
  @spec card_not_redrawn() :: String.t()
  def card_not_redrawn,
    do:
      "The date poll is open, but the bot could not redraw this card. Refresh it to see " <>
        "the poll."
end
