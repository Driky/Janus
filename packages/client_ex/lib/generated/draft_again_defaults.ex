defmodule Janus.Client.DraftAgainDefaults do
  @moduledoc """
  Provides struct and type for a DraftAgainDefaults
  """

  @type t :: %__MODULE__{
          description: String.t(),
          duration_minutes: integer | nil,
          mode: String.t(),
          time_zone: String.t() | nil,
          title: String.t()
        }

  defstruct [:description, :duration_minutes, :mode, :time_zone, :title]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      description: :string,
      duration_minutes: {:union, [:integer, :null]},
      mode: {:enum, ["fixed_date", "call_for_interest"]},
      time_zone: {:union, [:string, :null]},
      title: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:description, :duration_minutes, :mode, :time_zone, :title]
  end
end
