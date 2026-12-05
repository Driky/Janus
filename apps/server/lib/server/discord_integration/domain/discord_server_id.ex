defmodule Server.DiscordIntegration.Domain.DiscordServerId do
  @moduledoc """
  The ID of a Discord server (a guild, in Discord's API): a snowflake held
  as its decimal string, the form it travels in.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
