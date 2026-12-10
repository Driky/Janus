defmodule Janus.Client.TestInvitation do
  @moduledoc false
  # Stands in for a generated schema module with a required field that is
  # another schema or null, in the shape oapi_generator writes with the
  # client's renderer (see generator/renderer.ex).

  @type t :: %__MODULE__{guest: Janus.Client.TestGuest.t() | nil}

  defstruct [:guest]

  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [guest: {:union, [{Janus.Client.TestGuest, :t}, :null]}]
  end

  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:guest]
  end
end
