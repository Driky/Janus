defmodule Server.DiscordIntegration.Domain.ChannelId do
  @moduledoc """
  The ID of a Discord channel, such as a server's forum channel: a
  snowflake held as its decimal string (see
  `Server.DiscordIntegration.Domain.Snowflake`).
  """

  alias Server.DiscordIntegration.Domain.DomainError
  alias Server.DiscordIntegration.Domain.Snowflake

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @doc "The rule as a regular expression, for the API spec; see `Snowflake.pattern/0`."
  @spec pattern() :: String.t()
  def pattern, do: Snowflake.pattern()

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) do
    if Snowflake.valid?(value), do: {:ok, %__MODULE__{value: value}}, else: invalid()
  end

  @doc "The rule in words: the message a value that breaks it is refused with."
  @spec rule() :: String.t()
  def rule, do: "a Discord channel ID is the decimal string of a 64-bit snowflake"

  defp invalid, do: {:error, {:invalid, rule()}}
end
