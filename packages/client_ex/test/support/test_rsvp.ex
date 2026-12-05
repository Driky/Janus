defmodule Janus.Client.TestRsvp do
  @moduledoc false
  # Stands in for a generated schema module with an optional field, one its
  # schema does not list as required, in the shape oapi_generator writes with
  # the client's renderer (see generator/renderer.ex).

  @type t :: %__MODULE__{answer: String.t(), comment: String.t() | nil}

  defstruct [:answer, :comment]

  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [answer: {:enum, ["yes", "no"]}, comment: :string]
  end

  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:answer]
  end
end
