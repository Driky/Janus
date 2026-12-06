defmodule Server.EventPlanning.Domain.ChannelId do
  @moduledoc """
  The ID of a Discord channel an event's forum post reference names: the
  forum channel it is posted in, or the post itself, which Discord's API
  calls a thread, a channel too. A snowflake held as its decimal string
  (see `Server.EventPlanning.Domain.Snowflake`).
  """

  alias Server.EventPlanning.Domain.DomainError

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
