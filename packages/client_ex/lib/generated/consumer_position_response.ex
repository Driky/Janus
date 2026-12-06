defmodule Janus.Client.ConsumerPositionResponse do
  @moduledoc """
  Provides struct and type for a ConsumerPositionResponse
  """

  @type t :: %__MODULE__{consumer: String.t(), position: String.t() | nil}

  defstruct [:consumer, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [consumer: :string, position: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:consumer]
  end
end
