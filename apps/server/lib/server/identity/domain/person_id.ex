defmodule Server.Identity.Domain.PersonId do
  @moduledoc """
  The internal ID of a Person, never a Discord ID: a UUIDv7 (version 7,
  RFC 9562 variant), so IDs are ordered by creation time and B-tree indexes
  stay compact. Held in the canonical hyphenated lowercase form.

  The domain only checks IDs; new ones come from the repository
  (`Server.Identity.Domain.PersonRepository.next_id/0`).
  """

  alias Server.Identity.Domain.DomainError

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    if uuid_v7?(value), do: {:ok, %__MODULE__{value: value}}, else: invalid()
  end

  def new(_value), do: invalid()

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  defp uuid_v7?(
         <<a::binary-8, ?-, b::binary-4, ?-, c::binary-4, ?-, d::binary-4, ?-, e::binary-12>>
       ) do
    case Base.decode16(a <> b <> c <> d <> e, case: :lower) do
      {:ok, <<_time::48, 7::4, _rand_a::12, 0b10::2, _rand_b::62>>} -> true
      _other -> false
    end
  end

  defp uuid_v7?(_value), do: false

  defp invalid, do: {:error, {:invalid, "a PersonId is a UUIDv7"}}
end
