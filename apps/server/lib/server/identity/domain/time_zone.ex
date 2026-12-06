defmodule Server.Identity.Domain.TimeZone do
  @moduledoc """
  The IANA time zone a Person lives in, such as `Europe/Paris`, by its name
  as the IANA database spells it: a preference that prefills what asks for
  a zone, such as the form of a new event.

  Event Planning holds its own TimeZone for an event's zone: contexts share
  no domain types.
  """

  @enforce_keys [:name]
  defstruct [:name]

  @type t :: %__MODULE__{name: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(name), do: {:ok, %__MODULE__{name: name}}
end
