defmodule Server.EventPlanning.Application.StatedDatePoll do
  @moduledoc """
  A date poll as an organizer states it, in the request that opens it:
  its date options, each a start on the wall clock of an IANA time zone,
  `YYYY-MM-DDTHH:MM`, the duration in minutes and the zone they share,
  its deadline on the same wall clock, its bump setting and whether its
  clear leader is auto-accepted. `parse/2`
  turns it into the instants and values the domain's
  `Server.EventPlanning.Domain.DatePoll` is opened with, or names the
  field that breaks a rule, as the API's request body names it.
  """

  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone

  @typedoc """
  The poll as the organizer states it: `auto_accept`, left out, is false.
  """
  @type t :: %{
          required(:options) => [%{starts_at_local: String.t()}],
          required(:duration_minutes) => integer(),
          required(:time_zone) => String.t(),
          required(:deadline_at_local) => String.t(),
          required(:bump_every_day) => boolean(),
          optional(:auto_accept) => boolean()
        }

  @typedoc """
  The poll stated, as the domain takes it: the starts of its date
  options, as instants in the order stated, the duration and the time
  zone they share, its deadline as an instant, its bump setting and
  whether its clear leader is auto-accepted.
  """
  @type parsed :: %{
          starts: [DateTime.t()],
          duration: EventDuration.t(),
          time_zone: TimeZone.t(),
          deadline_at: DateTime.t(),
          bump_every_day: boolean(),
          auto_accept: boolean()
        }

  @typedoc "A field that breaks a rule: its path in the request, and why."
  @type invalid :: {:invalid, field_path :: [atom() | non_neg_integer(), ...], String.t()}

  @doc """
  The poll `stated` asks for at `now`, the current instant, or the first
  field that breaks a rule, in this order: the time zone, the duration,
  each date option's calendar day and time as the zone reads it (a time
  its clocks skip), the deadline's, then the poll's own rules
  (`Server.EventPlanning.Domain.DatePoll.openable/3`): how many date
  options it holds, a date option before `now` or repeating an earlier
  one, a deadline before `now` or not before the earliest date option.
  """
  @spec parse(t(), DateTime.t()) :: {:ok, parsed()} | {:error, invalid()}
  def parse(stated, now) do
    with {:ok, time_zone} <- valid([:time_zone], TimeZone.new(stated.time_zone)),
         {:ok, duration} <-
           valid([:duration_minutes], EventDuration.new(stated.duration_minutes)),
         {:ok, starts} <- starts(stated.options, time_zone),
         {:ok, deadline_at} <-
           instant([:deadline_at_local], "the deadline", stated.deadline_at_local, time_zone),
         :ok <- openable(starts, deadline_at, now) do
      {:ok,
       %{
         starts: starts,
         duration: duration,
         time_zone: time_zone,
         deadline_at: deadline_at,
         bump_every_day: stated.bump_every_day,
         auto_accept: Map.get(stated, :auto_accept, false)
       }}
    end
  end

  defp starts(options, time_zone) do
    options
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {option, index}, {:ok, starts} ->
      case instant(option_path(index), "the date option", option.starts_at_local, time_zone) do
        {:ok, start} -> {:cont, {:ok, [start | starts]}}
        {:error, invalid} -> {:halt, {:error, invalid}}
      end
    end)
    |> case do
      {:ok, starts} -> {:ok, Enum.reverse(starts)}
      {:error, invalid} -> {:error, invalid}
    end
  end

  # The instant the zone's wall clock reads `local`. The spec's pattern
  # lets through a day the calendar does not have, such as February 30,
  # which is refused here; a time the zone's clocks skip is refused by the
  # rule a schedule's start follows.
  defp instant(field_path, what, local, time_zone) do
    case NaiveDateTime.from_iso8601(local <> ":00") do
      {:ok, naive} ->
        existing(field_path, what, Schedule.instant(naive, time_zone), time_zone)

      {:error, _reason} ->
        {:error,
         {:invalid, field_path, "#{what} is a day and time of the calendar, YYYY-MM-DDTHH:MM"}}
    end
  end

  # The one way a wall clock reads no instant is a time its zone's clocks
  # skip, which a schedule says of its start: here it is said of `what`.
  defp existing(_field_path, _what, {:ok, instant}, _time_zone), do: {:ok, instant}

  defp existing(field_path, what, {:error, {:invalid, _of_a_start}}, time_zone) do
    {:error,
     {:invalid, field_path,
      "#{what} does not exist in #{time_zone.name}: its clocks skip that time that day"}}
  end

  defp openable(starts, deadline_at, now) do
    case DatePoll.openable(starts, deadline_at, now) do
      :ok -> :ok
      {:error, {broken, message}} -> {:error, {:invalid, field_path(broken), message}}
    end
  end

  defp field_path(:options), do: [:options]
  defp field_path({:option, index}), do: option_path(index)
  defp field_path(:deadline), do: [:deadline_at_local]

  defp option_path(index), do: [:options, index, :starts_at_local]

  defp valid(_field_path, {:ok, value}), do: {:ok, value}

  defp valid(field_path, {:error, {:invalid, message}}),
    do: {:error, {:invalid, field_path, message}}
end
