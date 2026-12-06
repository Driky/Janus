defmodule Janus.Client.SaveConsumerPositionRequest do
  @moduledoc """
  Provides struct and type for a SaveConsumerPositionRequest
  """

  @type t :: %__MODULE__{position: String.t()}

  defstruct [:position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [position: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:position]
  end
end
