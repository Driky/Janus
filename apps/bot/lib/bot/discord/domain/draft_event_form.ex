defmodule Bot.Discord.Domain.DraftEventForm do
  @moduledoc """
  The forms a member drafts an event with, one for each mode: the New
  event form, a fixed date's, which the Fixed date button opens under the
  custom ID `draft_event`, and the Call for interest form, which the Call
  for interest button opens under `draft_call_for_interest` (see
  `Bot.Discord.Domain.ModeChoice`). The Draft again button opens the form
  of the draft's mode, prefilled from the draft, under the custom ID
  `draft_again:<event_id>` or `draft_again_call_for_interest:<event_id>`,
  tied to that draft. This module holds their fields, and how the bot
  reads what was typed in them, in the form's mode. Discord hands a
  form's fields back as strings.

  The fixed date form requires its start, duration and time zone. The
  call for interest form takes them as a tentative date, optional: its
  start and duration both left empty mean no date yet. Drafting again
  prefills the duration, so a member drafting a call for interest with no
  date from it empties that too.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.Event

  # Never renamed: a form a member has open carries it, and Discord hands it
  # back with the submission (see the README's "Buttons"). The Draft again
  # form's is tied to the draft it is prefilled from. A form's actions are
  # routed apart from a button's, so the Draft again form's may share the
  # name of the button that opens it.
  @action "draft_event"
  @call_for_interest_action "draft_call_for_interest"
  @draft_again_action "draft_again"
  @draft_again_call_for_interest_action "draft_again_call_for_interest"

  @typedoc """
  A field of the form: its ID, which the submission hands back with what
  was typed, its label, a one-line (`:short`) or several-line
  (`:paragraph`) input, whether it must be filled, its bounds in
  characters, an example shown while it is empty, and what it is prefilled
  with, if anything.
  """
  @type field :: %{
          id: String.t(),
          label: String.t(),
          style: :short | :paragraph,
          required?: boolean(),
          min_length: non_neg_integer(),
          max_length: pos_integer(),
          placeholder: String.t() | nil,
          value: String.t() | nil
        }

  @typedoc """
  The form: its custom ID, in the format of a button's, its title and its
  fields, five at most.
  """
  @type t :: %{form_id: ButtonId.t(), title: String.t(), fields: [field(), ...]}

  @doc """
  The mode of a form submitted under the action `action`: the New event
  form and its Draft again form draft a fixed date, and the Call for
  interest form and its Draft again form a call for interest.
  """
  @spec mode(String.t()) :: mode()
  def mode(action) when action in [@action, @draft_again_action], do: :fixed_date

  def mode(action)
      when action in [@call_for_interest_action, @draft_again_call_for_interest_action],
      do: :call_for_interest

  @doc """
  The action, its custom ID, of the form of a new event in the mode
  `mode`: the New event form's (`draft_event`) or the Call for interest
  form's (`draft_call_for_interest`). Never renamed.
  """
  @spec action(mode()) :: String.t()
  def action(:fixed_date), do: @action
  def action(:call_for_interest), do: @call_for_interest_action

  @doc """
  The action of the Draft again form of the mode `mode`, tied to the draft
  it is prefilled from: `draft_again:<event_id>` for a fixed date, and
  `draft_again_call_for_interest:<event_id>` for a call for interest.
  Never renamed.
  """
  @spec draft_again_action(mode()) :: String.t()
  def draft_again_action(:fixed_date), do: @draft_again_action
  def draft_again_action(:call_for_interest), do: @draft_again_call_for_interest_action

  @typedoc """
  What the form is prefilled with: the time zone the server suggests for
  the member, and when the member drafts again from a draft, its title,
  description and duration in minutes too, never its start. A field left
  out of it, or nil, is left empty, showing its example: the bot never
  guesses a zone.
  """
  @type prefill :: %{
          optional(:title) => String.t() | nil,
          optional(:description) => String.t() | nil,
          optional(:duration_minutes) => pos_integer() | nil,
          optional(:time_zone) => String.t() | nil
        }

  @doc """
  The form of a new event in the mode `mode`, prefilled with `prefill`:
  for a fixed date, the New event form (`draft_event`), and for a call
  for interest, the Call for interest form (`draft_call_for_interest`).
  """
  @spec form(mode(), prefill()) :: t()
  def form(:fixed_date, prefill) do
    {:ok, form_id} = ButtonId.new(@action)
    build(form_id, :fixed_date, prefill)
  end

  def form(:call_for_interest, prefill) do
    {:ok, form_id} = ButtonId.new(@call_for_interest_action)
    build(form_id, :call_for_interest, prefill)
  end

  @doc """
  The Draft again form of the mode `mode`: the form of a new event in that
  mode, tied to the draft `event_id` it is prefilled from with `prefill`,
  so a refused submission's Try again can draft again from that draft.
  """
  @spec draft_again_form(mode(), String.t(), prefill()) :: t()
  def draft_again_form(mode, event_id, prefill) do
    {:ok, form_id} = ButtonId.new(draft_again_action(mode), event_id)
    build(form_id, mode, prefill)
  end

  defp build(form_id, mode, prefill) do
    %{
      form_id: form_id,
      title: title(mode),
      fields: [
        field("title", "Title", :short, true, 1, 100, value: Map.get(prefill, :title)),
        field("description", "Description", :paragraph, false, 0, 4000,
          value: prefill |> Map.get(:description) |> present()
        )
        | date_fields(mode, prefill)
      ]
    }
  end

  defp title(:fixed_date), do: "New event"
  defp title(:call_for_interest), do: "Call for interest"

  @doc """
  The date fields of a fixed date, all required, as the New event form
  has them and the Set date form takes them (`Bot.Discord.Domain.DateForm`):
  the start, the duration and the time zone, prefilled with `prefill`'s
  `:start` (as typed, `YYYY-MM-DD HH:MM`), `:duration_minutes` and
  `:time_zone`, each left empty when absent or nil.
  """
  @spec fixed_date_fields(%{
          optional(:start) => String.t() | nil,
          optional(:duration_minutes) => pos_integer() | nil,
          optional(:time_zone) => String.t() | nil
        }) :: [field(), ...]
  def fixed_date_fields(prefill), do: date_fields(:fixed_date, prefill)

  # Discord checks a required field before it lets the form be submitted,
  # and read/2 checks the rest.
  defp date_fields(:fixed_date, prefill) do
    [
      field("start", "Start (YYYY-MM-DD HH:MM, 24h)", :short, true, 16, 20,
        placeholder: "2027-03-14 19:30",
        value: Map.get(prefill, :start)
      ),
      field("duration", "Duration (such as 2h30, 90m or 1d)", :short, true, 2, 20,
        placeholder: "2h30",
        value: prefill |> Map.get(:duration_minutes) |> format_duration()
      ),
      field("time_zone", "Time zone (IANA, e.g. Europe/Paris)", :short, true, 1, 64,
        placeholder: "Europe/Paris",
        value: Map.get(prefill, :time_zone)
      )
    ]
  end

  # A call for interest's date is tentative and optional, which the labels
  # say within Discord's 45 characters. Drafting again prefills the
  # duration, so the start's example says the duration is emptied too
  # for no date.
  defp date_fields(:call_for_interest, prefill) do
    [
      field("start", "Tentative start, optional (YYYY-MM-DD HH:MM)", :short, false, 16, 20,
        placeholder: "24h, such as 2027-03-14 19:30. Leave it and Duration empty for no date yet"
      ),
      field("duration", "Tentative duration, optional (such as 2h30)", :short, false, 2, 20,
        placeholder: "2h30",
        value: prefill |> Map.get(:duration_minutes) |> format_duration()
      ),
      field("time_zone", "Time zone, optional (IANA, e.g. Europe/Paris)", :short, false, 1, 64,
        placeholder: "Europe/Paris",
        value: Map.get(prefill, :time_zone)
      )
    ]
  end

  # Discord may refuse an empty value, and an empty field comes back empty
  # anyway: the description of a draft with none is left without one.
  defp present(""), do: nil
  defp present(value), do: value

  defp field(id, label, style, required?, min_length, max_length, options) do
    %{
      id: id,
      label: label,
      style: style,
      required?: required?,
      min_length: min_length,
      max_length: max_length,
      placeholder: Keyword.get(options, :placeholder),
      value: Keyword.get(options, :value)
    }
  end

  @typedoc """
  The schedule a submitted form asks for: the start as the server takes
  it, the duration in minutes and the time zone's name, trimmed (the
  server says whether it knows it).
  """
  @type schedule :: %{
          starts_at_local: String.t(),
          duration_minutes: pos_integer(),
          time_zone: String.t()
        }

  @typedoc "The mode of the event the form drafts (see `t:Bot.Discord.Domain.Event.mode/0`)."
  @type mode :: Event.mode()

  @typedoc """
  The draft a submitted form asks for: the title and description as typed
  (the server trims the title and refuses one that is only whitespace),
  its mode, and its schedule, nil for a call for interest with no date.
  """
  @type draft :: %{
          title: String.t(),
          description: String.t(),
          mode: mode(),
          schedule: schedule() | nil
        }

  @typedoc """
  Why a submitted form asks for no draft the bot can send: a duration
  comes with no start, it cannot read the start or the duration, or a
  fixed date lacks its duration, its time zone or both.
  """
  @type read_error ::
          :missing_start
          | :invalid_start
          | :invalid_duration
          | :missing_duration
          | :missing_time_zone
          | :missing_duration_and_time_zone

  @doc """
  Reads the fields submitted in the form of the mode `mode`, by their
  IDs, into the draft they ask for, or says what keeps the bot from it. A
  field left empty may come back empty or not at all, and one of spaces
  only is empty.

  A fixed date needs its start, duration and time zone, refused in this
  order: the start it cannot read, an empty one included, then a duration
  or time zone missing, then the duration it cannot read.

  A call for interest's date is tentative and optional. With the start
  and duration both empty, the draft has no schedule, whatever the time
  zone holds (it is usually prefilled); with a duration typed but no
  start, readable or not, it is refused as `:missing_start`, as the bot
  cannot tell a forgotten start from a prefilled duration left in. With a
  start, the tentative date is read as a fixed date is.
  """
  @spec read(mode(), %{String.t() => String.t()}) :: {:ok, draft()} | {:error, read_error()}
  def read(mode, submitted) do
    with {:ok, schedule} <- read_schedule(mode, submitted) do
      {:ok,
       %{
         title: Map.get(submitted, "title", ""),
         description: Map.get(submitted, "description", ""),
         mode: mode,
         schedule: schedule
       }}
    end
  end

  defp read_schedule(mode, submitted) do
    start = typed(submitted, "start")
    duration = typed(submitted, "duration")

    case {mode, start} do
      {:call_for_interest, ""} -> no_date(duration)
      _dated -> read_date(start, duration, typed(submitted, "time_zone"))
    end
  end

  # A call for interest with no date leaves the duration empty too: a
  # duration with no start is a tentative date whose start is missing, or
  # a prefilled duration left in, and the bot cannot tell which.
  defp no_date(""), do: {:ok, nil}
  defp no_date(_duration), do: {:error, :missing_start}

  defp read_date(start, duration, time_zone) do
    with {:ok, starts_at_local} <- parse_start(start),
         :ok <- given(duration, time_zone),
         {:ok, duration_minutes} <- parse_duration(duration) do
      {:ok,
       %{
         starts_at_local: starts_at_local,
         duration_minutes: duration_minutes,
         time_zone: time_zone
       }}
    end
  end

  # What was typed in the field `id`, trimmed: empty when Discord handed
  # it back empty or not at all.
  defp typed(submitted, id), do: submitted |> Map.get(id, "") |> String.trim()

  # A date needs both its duration and its time zone.
  defp given("", ""), do: {:error, :missing_duration_and_time_zone}
  defp given("", _time_zone), do: {:error, :missing_duration}
  defp given(_duration, ""), do: {:error, :missing_time_zone}
  defp given(_duration, _time_zone), do: :ok

  # ISO 8601's order only: a day and month in another order read
  # differently from one country to the next.
  @start_format ~r/\A(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2})\z/

  @duration_format ~r/\A(?:(?<days>\d+)d)?\s*(?:(?<hours>\d+)h)?\s*(?:(?<minutes>\d+)(?<m>m)?)?\z/

  # The bounds the server takes: 1 minute to 30 days.
  @max_duration_minutes 43_200

  @doc """
  The start as typed, `YYYY-MM-DD HH:MM` on a 24-hour clock, or with a `T`
  in place of the space, as the server takes it: `YYYY-MM-DDTHH:MM`.
  """
  @spec parse_start(String.t()) :: {:ok, String.t()} | {:error, :invalid_start}
  def parse_start(typed) do
    with [_all, date, time] <- Regex.run(@start_format, String.trim(typed)),
         start = date <> "T" <> time,
         {:ok, _naive} <- NaiveDateTime.from_iso8601(start <> ":00") do
      {:ok, start}
    else
      _not_a_start -> {:error, :invalid_start}
    end
  end

  @doc """
  The duration as typed, in days (`d`), hours (`h`) and minutes (`m`), in
  that order, each optional, such as `90m`, `2h`, `2h30`, `2h30m`, `1d` or
  `1d4h`, in minutes. Minutes after hours may leave out their `m`.
  """
  @spec parse_duration(String.t()) :: {:ok, pos_integer()} | {:error, :invalid_duration}
  def parse_duration(typed) do
    with %{} = parts <-
           Regex.named_captures(@duration_format, typed |> String.trim() |> String.downcase()),
         true <- units_given?(parts),
         minutes = to_minutes(parts),
         true <- minutes in 1..@max_duration_minutes do
      {:ok, minutes}
    else
      _not_a_duration -> {:error, :invalid_duration}
    end
  end

  # A duration in the notation parse_duration/1 reads back to the same
  # minutes: days, hours, then minutes, each left out when nought, minutes
  # after hours without their m, as the field's example writes them.
  defp format_duration(nil), do: nil

  defp format_duration(minutes) do
    days = div(minutes, 1_440)
    hours = minutes |> rem(1_440) |> div(60)
    rest = rem(minutes, 60)

    unit(days, "d") <> unit(hours, "h") <> minutes_unit(rest, hours)
  end

  defp unit(0, _suffix), do: ""
  defp unit(count, suffix), do: Integer.to_string(count) <> suffix

  defp minutes_unit(0, _hours), do: ""
  defp minutes_unit(minutes, 0 = _hours), do: Integer.to_string(minutes) <> "m"
  defp minutes_unit(minutes, _hours), do: Integer.to_string(minutes)

  # Some unit is given, and minutes leave out their m only after hours.
  defp units_given?(%{"days" => "", "hours" => "", "minutes" => ""}), do: false
  defp units_given?(%{"hours" => "", "minutes" => minutes, "m" => ""}), do: minutes == ""
  defp units_given?(_parts), do: true

  defp to_minutes(%{"days" => days, "hours" => hours, "minutes" => minutes}),
    do: to_integer(days) * 1_440 + to_integer(hours) * 60 + to_integer(minutes)

  defp to_integer(""), do: 0
  defp to_integer(digits), do: String.to_integer(digits)
end
