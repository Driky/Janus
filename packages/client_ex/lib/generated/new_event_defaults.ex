defmodule Janus.Client.NewEventDefaults do
  @moduledoc """
  Provides struct and type for a NewEventDefaults
  """

  @type t :: %__MODULE__{time_zone: String.t() | nil}

  defstruct [:time_zone]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [time_zone: {:union, [:string, :null]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:time_zone]
  end
end
