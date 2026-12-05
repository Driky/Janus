defmodule Server.Identity.Domain.PersonId do
  @moduledoc """
  The internal ID of a Person, never a Discord ID: a UUIDv7, so IDs are
  ordered by creation time and B-tree indexes stay compact. Held in the
  canonical hyphenated lowercase form.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
