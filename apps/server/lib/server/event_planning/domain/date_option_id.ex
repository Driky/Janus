defmodule Server.EventPlanning.Domain.DateOptionId do
  @moduledoc """
  The internal ID of a date option: a UUIDv7 (version 7, RFC 9562 variant), so
  IDs are ordered by creation time and B-tree indexes stay compact. Held
  in the canonical hyphenated lowercase form.

  The domain only checks IDs; new ones come from the repository
  (`Server.EventPlanning.Domain.DatePollRepository`).
  """

  alias Server.EventPlanning.Domain.DomainError
  alias Server.EventPlanning.Domain.UuidV7

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) do
    if UuidV7.valid?(value), do: {:ok, %__MODULE__{value: value}}, else: invalid()
  end

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  defp invalid, do: {:error, {:invalid, "an DateOptionId is a UUIDv7"}}
end
