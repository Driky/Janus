defmodule Server.DiscordIntegration.Domain.ChannelId do
  @moduledoc """
  The ID of a Discord channel, such as a server's forum channel: a
  snowflake held as its decimal string (see
  `Server.DiscordIntegration.Domain.Snowflake`).
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}

  @doc "The rule in words: the message a value that breaks it is refused with."
  @spec rule() :: String.t()
  def rule, do: "a Discord channel ID is the decimal string of a 64-bit snowflake"
end
