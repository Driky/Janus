defmodule Server.EventPlanning.Domain.Schedule do
  @moduledoc """
  When an event takes place: its start as a UTC instant, the IANA time
  zone it is stated in, which shows its local time, and its duration. Its
  end derives from the start and the duration.

  An organizer states the start on the wall clock of the zone, and
  `from_local/4` turns it into the instant with the zone's rules, once, at
  that time: should the time zone database's rules for that zone change
  before the event, the instant keeps its UTC moment, and the local time
  it shows moves. The rules need the time zone database Elixir is
  configured with (`config :elixir, :time_zone_database`).
  """

  alias Server.EventPlanning.Domain.DomainError
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.TimeZone

  @enforce_keys [:starts_at, :time_zone, :duration]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          starts_at: DateTime.t(),
          time_zone: TimeZone.t(),
          duration: EventDuration.t()
        }

  @doc """
  The schedule starting at `starts_at_local` on the wall clock of
  `time_zone`, lasting `duration`, given `now`, the current instant: the
  start must not be before it (`not_past/2`).
  """
  @spec from_local(NaiveDateTime.t(), TimeZone.t(), EventDuration.t(), DateTime.t()) ::
          {:ok, t()} | {:error, DomainError.reason()}
  def from_local(
        %NaiveDateTime{} = starts_at_local,
        %TimeZone{} = time_zone,
        %EventDuration{} = duration,
        %DateTime{} = now
      ) do
    with {:ok, schedule} <- from_local(starts_at_local, time_zone, duration),
         :ok <- not_past(schedule, now) do
      {:ok, schedule}
    end
  end

  @doc """
  The schedule starting at `starts_at_local` on the wall clock of
  `time_zone`, lasting `duration`, whenever it starts: for a reschedule,
  which refuses a start that has passed only when it moves the moment
  (see `not_past/2`).
  """
  @spec from_local(NaiveDateTime.t(), TimeZone.t(), EventDuration.t()) ::
          {:ok, t()} | {:error, DomainError.reason()}
  def from_local(
        %NaiveDateTime{} = starts_at_local,
        %TimeZone{} = time_zone,
        %EventDuration{} = duration
      ) do
    with {:ok, starts_at} <- instant(starts_at_local, time_zone) do
      {:ok, %__MODULE__{starts_at: starts_at, time_zone: time_zone, duration: duration}}
    end
  end

  @doc """
  Whether `schedule` and `other` take place at the same moment: the same
  start instant, for as long, whatever zone each states it in. A change of
  zone alone keeps the moment, so a confirmation of Going for it still
  holds.
  """
  @spec same_moment?(t(), t()) :: boolean()
  def same_moment?(%__MODULE__{} = schedule, %__MODULE__{} = other),
    do:
      DateTime.compare(schedule.starts_at, other.starts_at) == :eq and
        schedule.duration == other.duration

  @doc "The instant the event ends: its start plus its duration."
  @spec ends_at(t()) :: DateTime.t()
  def ends_at(%__MODULE__{starts_at: starts_at, duration: duration}),
    do: DateTime.add(starts_at, duration.minutes, :minute)

  @doc """
  Whether the start of `schedule` has passed at `now`, the current
  instant: it is before it. A start at `now` has not passed. Drafting
  refuses such a start, and publishing a draft that has one.
  """
  @spec start_passed?(t(), DateTime.t()) :: boolean()
  def start_passed?(%__MODULE__{starts_at: starts_at}, %DateTime{} = now),
    do: DateTime.before?(starts_at, now)

  @doc """
  Whether the end of `schedule` has passed at `now`, the current instant:
  it is before it. An end at `now` has not passed, as a start at it has
  not: the event is over only once its last moment is behind it.
  """
  @spec end_passed?(t(), DateTime.t()) :: boolean()
  def end_passed?(%__MODULE__{} = schedule, %DateTime{} = now),
    do: DateTime.before?(ends_at(schedule), now)

  @doc """
  Refuses `schedule` when its start has passed at `now`, the current
  instant (`start_passed?/2`): an event is planned for a start to come.
  """
  @spec not_past(t(), DateTime.t()) :: :ok | {:error, DomainError.reason()}
  def not_past(%__MODULE__{} = schedule, %DateTime{} = now) do
    if start_passed?(schedule, now),
      do: {:error, {:invalid, "the start is in the past"}},
      else: :ok
  end

  @doc """
  The instant the wall clock of `time_zone` reads `local`. A time the zone
  skips when its clocks go forward is never read there, and is refused;
  one it reads twice when they go back is taken the first time, so the
  event starts no later than any reading of the organizer's words.
  """
  @spec instant(NaiveDateTime.t(), TimeZone.t()) ::
          {:ok, DateTime.t()} | {:error, DomainError.reason()}
  def instant(%NaiveDateTime{} = local, %TimeZone{name: name}) do
    case DateTime.from_naive(local, name) do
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
