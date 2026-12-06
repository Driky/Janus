defmodule Server.EventPlanning.Domain.Snowflake do
  @moduledoc """
  The rule every Discord ID follows: a snowflake, an unsigned 64-bit
  integer, held as its decimal string, the form it travels in (JavaScript
  cannot hold it as a number). Digits only, no leading zero, at most
  2^64 - 1.

  The Identity and Discord Integration contexts hold the same rule:
  contexts share no domain types, so each keeps its own copy of this small
  rule. The API spec checks the Discord server of a request with the
  pattern `Server.Identity.Domain.DiscordServerId.pattern/0` spells, which
  lets a valid ID followed by one final newline through; `valid?/1`
  refuses it, so the API answers it with a 422 all the same.
  """

  @max_snowflake 18_446_744_073_709_551_615

  @doc "Whether `value` is the decimal string of a snowflake."
  @spec valid?(term()) :: boolean()
  def valid?(value) when is_binary(value) do
    Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value) and String.to_integer(value) <= @max_snowflake
  end

  def valid?(_value), do: false
end
