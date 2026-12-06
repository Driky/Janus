defmodule Server.EventPlanning.Domain.Schedule do
  @moduledoc """
  When an event takes place, as its organizer means it: a start on the
  wall clock of an IANA time zone, to the minute, and a duration. That is
  the intent the context keeps; the start and end as UTC instants derive
  from it through the zone's rules, so a daylight saving change between
  the drafting and the event moves nothing the organizer stated.

  The rules on the local start need the time zone database Elixir is
  configured with (`config :elixir, :time_zone_database`).
  """

  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.TimeZone

  @enforce_keys [:starts_at_local, :time_zone, :duration, :starts_at, :ends_at]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          starts_at_local: NaiveDateTime.t(),
          time_zone: TimeZone.t(),
          duration: EventDuration.t(),
          starts_at: DateTime.t(),
          ends_at: DateTime.t()
        }

  @doc """
  The schedule starting at `starts_at_local` on the wall clock of
  `time_zone`, lasting `duration`, given `now`, the current instant.
  """
  @spec new(NaiveDateTime.t(), TimeZone.t(), EventDuration.t(), DateTime.t()) :: {:ok, t()}
  def new(
        %NaiveDateTime{} = starts_at_local,
        %TimeZone{} = time_zone,
        %EventDuration{} = duration,
        %DateTime{} = _now
      ) do
    {:ok, local_start} = DateTime.from_naive(starts_at_local, time_zone.name)
    starts_at = DateTime.shift_zone!(local_start, "Etc/UTC")

    {:ok,
     %__MODULE__{
       starts_at_local: starts_at_local,
       time_zone: time_zone,
       duration: duration,
       starts_at: starts_at,
       ends_at: DateTime.add(starts_at, duration.minutes, :minute)
     }}
  end
end
