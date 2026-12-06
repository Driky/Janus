defmodule Bot.Discord.Domain.DraftEventForm do
  @moduledoc """
  The form a member drafts an event with, which the New event button opens
  (and, later, `/event new`): its fields, and how the bot reads what was
  typed in them. Discord hands a form's fields back as strings.
  """

  # ISO 8601's order only: a day and month in another order read
  # differently from one country to the next.
  @start_format ~r/\A(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2})\z/

  @duration_format ~r/\A(?:(\d+)d)?\s*(?:(\d+)h)?\s*(?:(\d+)m?)?\z/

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
  @spec parse_duration(String.t()) :: {:ok, pos_integer()}
  def parse_duration(typed) do
    [_all | parts] = Regex.run(@duration_format, typed |> String.trim() |> String.downcase())
    [days, hours, minutes] = Enum.map(Enum.take(parts ++ ["", "", ""], 3), &to_integer/1)
    {:ok, days * 1_440 + hours * 60 + minutes}
  end

  defp to_integer(""), do: 0
  defp to_integer(digits), do: String.to_integer(digits)
end
