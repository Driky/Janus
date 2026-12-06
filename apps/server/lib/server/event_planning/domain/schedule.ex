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

  alias Server.EventPlanning.Domain.DomainError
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
  `time_zone`, lasting `duration`, given `now`, the current instant: the
  start must not be before it.
  """
  @spec new(NaiveDateTime.t(), TimeZone.t(), EventDuration.t(), DateTime.t()) ::
          {:ok, t()} | {:error, DomainError.reason()}
  def new(
        %NaiveDateTime{} = starts_at_local,
        %TimeZone{} = time_zone,
        %EventDuration{} = duration,
        %DateTime{} = now
      ) do
    with {:ok, starts_at} <- starts_at(starts_at_local, time_zone),
         :ok <- not_past(starts_at, now) do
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

  defp not_past(starts_at, now) do
    if DateTime.before?(starts_at, now),
      do: {:error, {:invalid, "the start is in the past"}},
      else: :ok
  end

  # The instant the wall clock of the zone reads the local start. A time
  # the zone skips when its clocks go forward is never read there; one it
  # reads twice when they go back is taken the first time, so the event
  # starts no later than any reading of the organizer's words.
  defp starts_at(starts_at_local, %TimeZone{name: name}) do
    case DateTime.from_naive(starts_at_local, name) do
      {:ok, local_start} ->
        {:ok, DateTime.shift_zone!(local_start, "Etc/UTC")}

      {:ambiguous, first, _second} ->
        {:ok, DateTime.shift_zone!(first, "Etc/UTC")}

      {:gap, _just_before, _just_after} ->
        {:error,
         {:invalid, "the start does not exist in #{name}: its clocks skip that time that day"}}
    end
  end
end
