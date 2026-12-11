defmodule Bot.Discord.Domain.EventId do
  @moduledoc """
  The form of an event's ID, its EventId, as the server writes it: a
  UUID, lowercase and hyphenated, in groups of 8, 4, 4, 4 and 12 hex
  digits. The server mints version 7, but the bot needs only the form,
  to tell an event's ID from anything else before it asks the server: a
  button's event ID (`Bot.Discord.Domain.ButtonId`), and the value of
  `/event view`'s name (`Bot.Discord.Domain.EventChoice`).
  """

  @format ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  @doc "Whether `value` has the form of an event's ID."
  @spec valid?(term()) :: boolean()
  def valid?(value), do: is_binary(value) and Regex.match?(@format, value)
end
