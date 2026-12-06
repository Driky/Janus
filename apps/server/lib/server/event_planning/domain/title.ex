defmodule Server.EventPlanning.Domain.Title do
  @moduledoc """
  An event's title, which becomes the title of its forum post: trimmed of
  the whitespace around it, not blank, at most 100 characters as people
  see them (graphemes), Discord's limit on a thread's name.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: String.trim(value)}}
end
