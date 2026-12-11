defmodule Janus.Client.TestTicket do
  @moduledoc false
  # Stands in for a generated schema module with two required fields, one
  # whose type allows null and one whose type does not, in the shape
  # oapi_generator writes with the client's renderer (see
  # generator/renderer.ex).

  @type t :: %__MODULE__{seat: String.t(), holder: String.t() | nil}

  defstruct [:seat, :holder]

  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [seat: :string, holder: {:union, [:string, :null]}]
  end

  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:seat, :holder]
  end
end
