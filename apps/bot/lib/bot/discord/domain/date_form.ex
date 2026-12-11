defmodule Bot.Discord.Domain.DateForm do
  @moduledoc """
  The Set date form, which the setup card's Set date button opens under
  the custom ID `set_date:<event_id>`, tied to the event whose date it
  sets: the New event form's date fields (the start on the wall clock of
  an IANA time zone, the duration and the time zone), all required, since
  the date it sets is fixed for good.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.EventSchedule

  # Never renamed: a form a member has open carries it, and Discord hands
  # it back with the submission (see the README's "Buttons"). A form's
  # actions are routed apart from a button's, so it shares the name of the
  # button that opens it.
  @action "set_date"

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

  @doc "The form that sets the date of the event `event_id`, prefilled with `prefill`."
  @spec form(String.t(), prefill()) :: DraftEventForm.t()
  def form(event_id, prefill) do
    {:ok, form_id} = ButtonId.new(@action, event_id)
    %{form_id: form_id, title: "Set date", fields: DraftEventForm.fixed_date_fields(prefill)}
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
end
