defmodule Janus.Client.TestEvent do
  @moduledoc false
  # Stands in for a generated schema module that nests another schema, in the
  # shape oapi_generator writes with the client's renderer (see
  # generator/renderer.ex).

  @type t :: %__MODULE__{title: String.t(), guests: [Janus.Client.TestGuest.t()]}

  defstruct [:guests, :title]

  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [guests: [{Janus.Client.TestGuest, :t}], title: :string]
  end

  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:guests, :title]
  end
end
