defmodule Server.EventPlanning.Domain.Description do
  @moduledoc """
  What an event is about, as the organizer wrote it, whitespace included:
  at most 4000 characters as people see them (graphemes), Discord's limit
  on a form's paragraph field. It may be empty.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
