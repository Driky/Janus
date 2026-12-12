defmodule Server.EventPlanning.Application.StatedSchedule do
  @moduledoc """
  A schedule as an organizer states it, in a request that drafts an event
  or sets its date: the start on the wall clock of an IANA time zone,
  `YYYY-MM-DDTHH:MM`, the zone's IANA name and the duration in minutes.
  `parse/2` turns it into the domain's
  `Server.EventPlanning.Domain.Schedule`, by the same rules for both
  requests, or names the field that breaks one, under `schedule`, as the
  API's request bodies name it.
  """

  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone

  @typedoc """
  The schedule as the organizer states it: the start on the wall clock of
  the zone, `YYYY-MM-DDTHH:MM`, the zone's IANA name and the duration in
  minutes.
  """
  @type t :: %{
          starts_at_local: String.t(),
          time_zone: String.t(),
          duration_minutes: integer()
        }

  @doc """
  The schedule `stated` asks for at `now`, the current instant, or the
  first field that breaks a rule, in this order: the start's calendar day
  and time, the time zone, the duration, then the start as the zone reads
  it (a time its clocks skip) and against `now` (a start before it).
  """
  @spec parse(t(), DateTime.t()) ::
          {:ok, Schedule.t()}
          | {:error, {:invalid, field_path :: [atom(), ...], message :: String.t()}}
  def parse(stated, now) do
    with {:ok, schedule} <- parse_any_start(stated),
         :ok <- not_past(schedule, now),
         do: {:ok, schedule}
  end

  @doc """
  The schedule `stated` asks for, whenever it starts, or the first field
  that breaks a rule, in the order of `parse/2` but for the start against
  the current instant, which a reschedule checks (`not_past/2`) only when
  it moves the moment.
  """
  @spec parse_any_start(t()) ::
          {:ok, Schedule.t()}
          | {:error, {:invalid, field_path :: [atom(), ...], message :: String.t()}}
  def parse_any_start(stated) do
    with {:ok, starts_at_local} <- starts_at_local(stated.starts_at_local),
         {:ok, time_zone} <- valid([:schedule, :time_zone], TimeZone.new(stated.time_zone)),
         {:ok, duration} <-
           valid([:schedule, :duration_minutes], EventDuration.new(stated.duration_minutes)) do
      valid(
        [:schedule, :starts_at_local],
        Schedule.from_local(starts_at_local, time_zone, duration)
      )
    end
  end

  @doc """
  Refuses `schedule` when its start is before `now`, the current instant,
  naming the start's field.
  """
  @spec not_past(Schedule.t(), DateTime.t()) ::
          :ok | {:error, {:invalid, field_path :: [atom(), ...], message :: String.t()}}
  def not_past(schedule, now) do
    case Schedule.not_past(schedule, now) do
      :ok ->
        :ok

      {:error, {:invalid, message}} ->
        {:error, {:invalid, [:schedule, :starts_at_local], message}}
    end
  end

  @doc """
  The start `starts_at_local` names on the wall clock, with no zone yet.
  The spec's pattern lets through a day the calendar does not have, such
  as February 30, which is refused here.
  """
  @spec starts_at_local(String.t()) ::
          {:ok, NaiveDateTime.t()}
          | {:error, {:invalid, field_path :: [atom(), ...], message :: String.t()}}
  def starts_at_local(starts_at_local) do
    case NaiveDateTime.from_iso8601(starts_at_local <> ":00") do
      {:ok, naive} ->
        {:ok, naive}

      {:error, _reason} ->
        {:error,
         {:invalid, [:schedule, :starts_at_local],
          "the start is a day and time of the calendar, YYYY-MM-DDTHH:MM"}}
    end
  end

  defp valid(_field_path, {:ok, value}), do: {:ok, value}

  defp valid(field_path, {:error, {:invalid, message}}),
    do: {:error, {:invalid, field_path, message}}
end
