defmodule Bot.Discord.Domain.DatePoll do
  @moduledoc """
  An event's current date poll as the server gives it, as plain data: its
  ID, whether it is `open` or `closed`, its poll deadline as a UTC
  instant, the duration, in minutes, and the IANA time zone its date
  options share, its bump setting, and its date options, earliest start
  first, each with its ID and its start as a UTC instant.

  The cards show it where they show an event's date, while the event
  picks a date and so has no schedule.
  """

  @enforce_keys [
    :date_poll_id,
    :status,
    :deadline_at,
    :duration_minutes,
    :time_zone,
    :bump_every_day,
    :options
  ]
  defstruct @enforce_keys

  @typedoc "A date option: its ID and the instant the event would start."
  @type option :: %{option_id: String.t(), starts_at: DateTime.t()}

  @type t :: %__MODULE__{
          date_poll_id: String.t(),
          status: String.t(),
          deadline_at: DateTime.t(),
          duration_minutes: pos_integer(),
          time_zone: String.t(),
          bump_every_day: boolean(),
          options: [option(), ...]
        }
end
