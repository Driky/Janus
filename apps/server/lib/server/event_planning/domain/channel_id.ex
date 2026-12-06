defmodule Server.EventPlanning.Domain.ChannelId do
  @moduledoc """
  The ID of a Discord channel an event's forum post reference names: the
  forum channel it is posted in, or the post itself, which Discord's API
  calls a thread, a channel too. A snowflake held as its decimal string
  (see `Server.EventPlanning.Domain.Snowflake`).
  """

  alias Server.EventPlanning.Domain.DomainError
  alias Server.EventPlanning.Domain.Snowflake

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) do
    if Snowflake.valid?(value), do: {:ok, %__MODULE__{value: value}}, else: invalid()
  end

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  @doc "The rule in words: the message a value that breaks it is refused with."
  @spec rule() :: String.t()
  def rule, do: "a Discord channel ID is the decimal string of a 64-bit snowflake"

  defp invalid, do: {:error, {:invalid, rule()}}
end
