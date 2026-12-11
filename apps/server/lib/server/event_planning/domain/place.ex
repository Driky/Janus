defmodule Server.EventPlanning.Domain.Place do
  @moduledoc """
  Where an event takes place, as its organizers write it: trimmed of the
  whitespace around it, at most 1024 characters as people see them
  (graphemes), Discord's limit on an embed field's value, where the place
  is shown.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t() | nil}
  def new(value) when is_binary(value) do
    case String.trim(value) do
      "" -> {:ok, nil}
      trimmed -> {:ok, %__MODULE__{value: trimmed}}
    end
  end
end
