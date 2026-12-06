defmodule Server.EventPlanning.Domain.PersonId do
  @moduledoc """
  The internal ID of a Person, as Event Planning names an event's
  organizers: a UUIDv7 in the canonical hyphenated lowercase form, never a
  Discord ID. The Identity and Access context owns Persons; contexts share
  no domain types, so this context keeps its own PersonId, and trusts the
  web layer to have checked with that context that the Person exists.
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

  defp invalid, do: {:error, {:invalid, "a PersonId is a UUIDv7"}}
end
