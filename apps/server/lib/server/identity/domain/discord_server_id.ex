defmodule Server.Identity.Domain.DiscordServerId do
  @moduledoc """
  The ID of a Discord server (a guild, in Discord's API): a snowflake held
  as its decimal string (see `Server.Identity.Domain.Snowflake` for the
  rule). A server admin is server admin of one Discord server, named by it.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}

  @doc "The rule in words: the message a value that breaks it is refused with."
  @spec rule() :: String.t()
  def rule, do: "a Discord server ID is the decimal string of a 64-bit snowflake"
end
