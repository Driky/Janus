defmodule Janus.Client.TestSetting do
  @moduledoc false
  # Stands in for a generated schema module with boolean fields, one
  # required and one optional, and a required field that may be null, in the
  # shape oapi_generator writes with the client's renderer (see
  # generator/renderer.ex).

  @type t :: %__MODULE__{enabled: boolean, muted: boolean | nil, note: String.t() | nil}

  defstruct [:enabled, :muted, :note]

  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [enabled: :boolean, muted: :boolean, note: {:union, [:string, :null]}]
  end

  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:enabled, :note]
  end
end
