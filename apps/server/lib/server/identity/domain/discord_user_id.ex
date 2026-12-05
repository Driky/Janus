defmodule Server.Identity.Domain.DiscordUserId do
  @moduledoc """
  The ID of a Discord user: a snowflake, an unsigned 64-bit integer, held as
  its decimal string, the form it travels in (JavaScript cannot hold it as a
  number).
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
