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
end
