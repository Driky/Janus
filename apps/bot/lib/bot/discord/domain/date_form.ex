defmodule Bot.Discord.Domain.DateForm do
  @moduledoc """
  The Set date form, which the setup card's Set date button opens under
  the custom ID `set_date:<event_id>`, tied to the event whose date it
  sets: the New event form's date fields (the start on the wall clock of
  an IANA time zone, the duration and the time zone), all required, since
  the date it sets is fixed for good. The Reschedule form, which the setup
  card's Reschedule button opens on a scheduled event, shares its fields,
  prefilled the same way with the event's current date, under its own
  custom ID, `reschedule:<event_id>`, whose submission moves the date
  (`reschedule_form/2`), and its refusals are said in its own words
  (`reschedule_failure/1`).
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.EventSchedule

  # Never renamed: a form a member has open carries it, and Discord hands
  # it back with the submission (see the README's "Buttons"). A form's
  # actions are routed apart from a button's, so it shares the name of the
  # button that opens it.
  @action "set_date"
  @reschedule_action "reschedule"

  @doc "The action of the Set date form, tied to the event. Never renamed."
  @spec action() :: String.t()
  def action, do: @action

  @typedoc """
  What the form is prefilled with: the start as typed, `YYYY-MM-DD HH:MM`
  on the wall clock of the zone, the duration in minutes and the zone's
  IANA name, each nil, or left out, to leave its field empty.
  """
  @type prefill :: %{
          optional(:start) => String.t() | nil,
          optional(:duration_minutes) => pos_integer() | nil,
          optional(:time_zone) => String.t() | nil
        }

  @doc """
  The action of the Reschedule form, tied to the event, the name of the
  setup card's Reschedule button that opens it. Never renamed.
  """
  @spec reschedule_action() :: String.t()
  def reschedule_action, do: @reschedule_action

  @doc "The form that sets the date of the event `event_id`, prefilled with `prefill`."
  @spec form(String.t(), prefill()) :: DraftEventForm.t()
  def form(event_id, prefill) do
    {:ok, form_id} = ButtonId.new(@action, event_id)
    %{form_id: form_id, title: "Set date", fields: DraftEventForm.fixed_date_fields(prefill)}
  end

  @doc """
  The form that moves the date of the scheduled event `event_id`,
  prefilled with `prefill`: the Set date form's fields, under the
  Reschedule form's own action, so its submission reschedules.
  """
  @spec reschedule_form(String.t(), prefill()) :: DraftEventForm.t()
  def reschedule_form(event_id, prefill) do
    {:ok, form_id} = ButtonId.new(@reschedule_action, event_id)
    %{form(event_id, prefill) | form_id: form_id, title: "Reschedule"}
  end

  @doc """
  What the form is prefilled with for an event whose schedule is
  `schedule`, its tentative date: the start on the wall clock of its own
  zone, as the member would type it, its duration and its zone; the start
  is left to type when the bot does not know the zone. An event with no
  date (nil) gets what the Call for interest form prefills:
  `suggested_zone`, the zone the server suggests for the member, nil for
  none.
  """
  @spec prefill(EventSchedule.t() | nil, String.t() | nil) :: prefill()
  def prefill(nil, suggested_zone), do: %{time_zone: suggested_zone}

  def prefill(%EventSchedule{} = schedule, _suggested_zone) do
    dated = %{duration_minutes: schedule.duration_minutes, time_zone: schedule.time_zone}

    # A zone the bot's time zone database does not know (the server's may
    # be newer) gives no wall clock: the start is left to type.
    case DateTime.shift_zone(schedule.starts_at, schedule.time_zone) do
      {:ok, local} -> Map.put(dated, :start, Calendar.strftime(local, "%Y-%m-%d %H:%M"))
      {:error, _reason} -> dated
    end
  end

  @doc """
  The schedule a submitted form asks for, from its fields by their IDs,
  read as the New event form's are
  (`Bot.Discord.Domain.DraftEventForm.read/2` for a fixed date), or what
  keeps the bot from it.
  """
  @spec read(%{String.t() => String.t()}) ::
          {:ok, DraftEventForm.schedule()} | {:error, DraftEventForm.read_error()}
  def read(submitted) do
    with {:ok, %{schedule: schedule}} <- DraftEventForm.read(:fixed_date, submitted),
         do: {:ok, schedule}
  end

  @typedoc """
  Why a submitted Set date form did not set the date: what keeps the bot
  from reading it (`t:Bot.Discord.Domain.DraftEventForm.read_error/0`, all
  of them but `:missing_start`, which only a call for interest's optional
  start gives: an empty start here is one it cannot read), why
  the server did not set it
  (`t:Bot.Discord.Application.Server.set_date_failure/0`), or a crash in
  the bot (`:crashed`).
  """
  @type failure ::
          :invalid_start
          | :invalid_duration
          | :missing_duration
          | :missing_time_zone
          | :missing_duration_and_time_zone
          | :not_found
          | :not_an_organizer
          | :not_published
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :unknown_time_zone
          | {:refused_start, String.t()}
          | :unavailable
          | :rejected
          | :crashed

  # What a refusal says of each form: what was not done, and the button
  # that opens the form again.
  @set_date_words %{prefix: "Could not set the date: ", button: "Set date"}
  @reschedule_words %{prefix: "Could not reschedule: ", button: "Reschedule"}

  @doc """
  What the member is told, privately, when the date was not set and the
  setup card left as it was: why, and what may fix it. A form cannot be
  reopened from its refusal, so what the member can put right says to
  click Set date again.
  """
  @spec failure(failure()) :: String.t()
  def failure(:not_an_organizer),
    do: @set_date_words.prefix <> "only the event's organizers can set it."

  def failure(:already_scheduled),
    do: @set_date_words.prefix <> "the event is scheduled already, its date fixed."

  def failure(reason), do: refusal(@set_date_words, reason)

  @typedoc """
  Why a submitted Reschedule form did not move the date: as for Set date
  (`t:failure/0`), but for an event whose date is not set yet
  (`:not_scheduled`) where Set date has one scheduled already, as the
  server says (`t:Bot.Discord.Application.Server.reschedule_failure/0`).
  """
  @type reschedule_failure ::
          :invalid_start
          | :invalid_duration
          | :missing_duration
          | :missing_time_zone
          | :missing_duration_and_time_zone
          | :not_found
          | :not_an_organizer
          | :not_published
          | :not_scheduled
          | :already_took_place
          | :already_cancelled
          | :unknown_time_zone
          | {:refused_start, String.t()}
          | :unavailable
          | :rejected
          | :crashed

  @doc """
  What the member is told, privately, when the event was not rescheduled
  and the setup card left as it was: why, and what may fix it, in the
  words of `failure/1`, what the member can put right saying to click
  Reschedule again. An event whose date is not set yet, a card drawn
  before a Refresh would show it, is told to set it with Set date.
  """
  @spec reschedule_failure(reschedule_failure()) :: String.t()
  def reschedule_failure(:not_an_organizer),
    do: @reschedule_words.prefix <> "only the event's organizers can reschedule it."

  def reschedule_failure(:not_scheduled),
    do:
      @reschedule_words.prefix <>
        "the event's date is not set yet. Refresh this card and click Set date to set it."

  def reschedule_failure(reason), do: refusal(@reschedule_words, reason)

  defp refusal(words, :not_found), do: words.prefix <> "this event is no longer available to you."

  defp refusal(words, :not_published),
    do:
      words.prefix <>
        "the event is a draft. Publish it with its date, or draft it again with one."

  defp refusal(words, :already_took_place), do: words.prefix <> "the event already took place."
  defp refusal(words, :already_cancelled), do: words.prefix <> "the event is cancelled."

  defp refusal(words, :invalid_start),
    do:
      words.prefix <>
        "write the start as YYYY-MM-DD HH:MM on a 24-hour clock, such as 2027-03-14 19:30, " <>
        "then click #{words.button} again."

  defp refusal(words, :invalid_duration),
    do:
      words.prefix <>
        "write the duration in days, hours and minutes, such as 2h30, 90m or 1d, from 1 " <>
        "minute to 30 days, then click #{words.button} again."

  defp refusal(words, :missing_duration),
    do: words.prefix <> "a start needs a duration, such as 2h30, 90m or 1d. " <> again(words)

  defp refusal(words, :missing_time_zone),
    do:
      words.prefix <>
        "a start needs a time zone, an IANA name such as Europe/Paris. " <> again(words)

  defp refusal(words, :missing_duration_and_time_zone),
    do:
      words.prefix <>
        "a start needs a duration, such as 2h30, and a time zone, an IANA name such as " <>
        "Europe/Paris. " <> again(words)

  defp refusal(words, :unknown_time_zone),
    do:
      words.prefix <>
        "the server does not know that time zone. Use an IANA name, such as Europe/Paris or " <>
        "America/New_York, then click #{words.button} again."

  defp refusal(words, {:refused_start, why}), do: words.prefix <> why <> ". " <> again(words)

  defp refusal(words, :unavailable),
    do: words.prefix <> "the server could not be reached or failed. Try again in a moment."

  defp refusal(words, :rejected),
    do: words.prefix <> "the server refused. Ask whoever runs the bot, whose log says why."

  defp refusal(words, :crashed),
    do:
      words.prefix <>
        "something went wrong in the bot. Try again, and if it happens again, ask whoever " <>
        "runs the bot."

  defp again(words), do: "Click #{words.button} again."

  @doc """
  What the member is told, privately, when the date was set but drawing
  the setup card again failed in the bot: the date is set, and Refresh
  shows it, so they need not set it again.
  """
  @spec card_not_redrawn() :: String.t()
  def card_not_redrawn,
    do: "The date is set, but the bot could not redraw this card. Refresh it to see the date."

  @doc """
  What the member is told, privately, when the event was rescheduled but
  drawing the setup card again failed in the bot: it is rescheduled, and
  Refresh shows the new date, so they need not reschedule it again.
  """
  @spec reschedule_card_not_redrawn() :: String.t()
  def reschedule_card_not_redrawn,
    do:
      "The event is rescheduled, but the bot could not redraw this card. Refresh it to see " <>
        "the new date."
end
