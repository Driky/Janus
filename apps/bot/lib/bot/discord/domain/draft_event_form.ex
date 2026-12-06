defmodule Bot.Discord.Domain.DraftEventForm do
  @moduledoc """
  The form a member drafts an event with, which the New event button opens
  (and, later, `/event new`): its fields, and how the bot reads what was
  typed in them. Discord hands a form's fields back as strings.
  """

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

  # Some unit is given, and minutes leave out their m only after hours.
  defp units_given?(%{"days" => "", "hours" => "", "minutes" => ""}), do: false
  defp units_given?(%{"hours" => "", "minutes" => minutes, "m" => ""}), do: minutes == ""
  defp units_given?(_parts), do: true

  defp to_minutes(%{"days" => days, "hours" => hours, "minutes" => minutes}),
    do: to_integer(days) * 1_440 + to_integer(hours) * 60 + to_integer(minutes)

  defp to_integer(""), do: 0
  defp to_integer(digits), do: String.to_integer(digits)
end
