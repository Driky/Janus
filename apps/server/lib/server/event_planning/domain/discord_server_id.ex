defmodule Server.EventPlanning.Domain.DiscordServerId do
  @moduledoc """
  The ID of the Discord server (a guild, in Discord's API) an event belongs
  to, whose forum it is posted in: a snowflake held as its decimal string
  (see `Server.EventPlanning.Domain.Snowflake`).
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
