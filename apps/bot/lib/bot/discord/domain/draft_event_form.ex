defmodule Bot.Discord.Domain.DraftEventForm do
  @moduledoc """
  The form a member drafts an event with, which the New event button opens
  (and, later, `/event new`): its fields, and how the bot reads what was
  typed in them. Discord hands a form's fields back as strings.
  """

  @doc """
  The start as typed, `YYYY-MM-DD HH:MM` on a 24-hour clock, or with a `T`
  in place of the space, as the server takes it: `YYYY-MM-DDTHH:MM`.
  """
  @spec parse_start(String.t()) :: {:ok, String.t()}
  def parse_start(typed) do
    [date, time] = typed |> String.trim() |> String.split([" ", "T"])
    {:ok, date <> "T" <> time}
  end
end
