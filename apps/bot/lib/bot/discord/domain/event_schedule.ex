defmodule Bot.Discord.Domain.EventSchedule do
  @moduledoc """
  When an event takes place, as the server says it: its start and end as
  UTC instants, the IANA time zone its organizer stated the start in, and
  its duration in minutes, and whether the date is tentative, the
  organizers' guess so far: a call for interest's, until one of its
  organizers sets the date or auto-accept chooses it.
  """

  @enforce_keys [:starts_at, :ends_at, :time_zone, :duration_minutes]
  defstruct @enforce_keys ++ [tentative: false]

  @type t :: %__MODULE__{
          starts_at: DateTime.t(),
          ends_at: DateTime.t(),
          time_zone: String.t(),
          duration_minutes: pos_integer(),
          tentative: boolean()
        }
end
