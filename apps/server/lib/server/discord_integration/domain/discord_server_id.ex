defmodule Server.DiscordIntegration.Domain.DiscordServerId do
  @moduledoc """
  The ID of a Discord server (a guild, in Discord's API): a snowflake, an
  unsigned 64-bit integer, held as its decimal string, the form it travels
  in. Digits only, no leading zero, at most 2^64 - 1.
  """

  alias Server.DiscordIntegration.Domain.DomainError

  @max_snowflake "18446744073709551615"

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value) and
         String.to_integer(value) <= String.to_integer(@max_snowflake) do
      {:ok, %__MODULE__{value: value}}
    else
      invalid()
    end
  end

  def new(_value), do: invalid()

  @doc "The rule in words: the message a value that breaks it is refused with."
  @spec rule() :: String.t()
  def rule, do: "a Discord server ID is the decimal string of a 64-bit snowflake"

  defp invalid, do: {:error, {:invalid, rule()}}
end
