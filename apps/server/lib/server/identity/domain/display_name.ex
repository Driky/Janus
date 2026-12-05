defmodule Server.Identity.Domain.DisplayName do
  @moduledoc """
  The name a Person goes by, as others see it.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value) when is_binary(value), do: {:ok, %__MODULE__{value: String.trim(value)}}
end
