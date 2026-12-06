defmodule Server.EventPlanning.Domain.PersonId do
  @moduledoc """
  The internal ID of a Person, as Event Planning names an event's
  organizers: a UUIDv7 in the canonical hyphenated lowercase form, never a
  Discord ID. The Identity and Access context owns Persons; contexts share
  no domain types, so this context keeps its own PersonId, and trusts the
  web layer to have checked with that context that the Person exists.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
