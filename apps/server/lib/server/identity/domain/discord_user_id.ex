defmodule Server.Identity.Domain.DiscordUserId do
  @moduledoc """
  The ID of a Discord user: a snowflake, an unsigned 64-bit integer, held as
  its decimal string, the form it travels in (JavaScript cannot hold it as a
  number). Digits only, no leading zero, at most 2^64 - 1.
  """

  alias Server.Identity.Domain.DomainError

  @max_snowflake 0xFFFF_FFFF_FFFF_FFFF

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    if Regex.match?(~r/\A[1-9][0-9]{0,19}\z/, value) and
         String.to_integer(value) <= @max_snowflake do
      {:ok, %__MODULE__{value: value}}
    else
      invalid()
    end
  end

  def new(_value), do: invalid()

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value), do: value |> new() |> DomainError.unwrap!()

  defp invalid,
    do: {:error, {:invalid, "a Discord user ID is the decimal string of a 64-bit snowflake"}}
end
