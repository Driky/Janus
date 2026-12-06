defmodule Server.EventPlanning.Domain.TimeZone do
  @moduledoc """
  The IANA time zone an event's start is stated in, such as
  `Europe/Paris`, by its name as the IANA database spells it.
  """

  @enforce_keys [:name]
  defstruct [:name]

  @type t :: %__MODULE__{name: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(name), do: {:ok, %__MODULE__{name: name}}
end
