defmodule Janus.Client.NewEventDefaults do
  @moduledoc """
  Provides struct and type for a NewEventDefaults
  """

  @type t :: %__MODULE__{has_forum_channel: boolean, time_zone: String.t() | nil}

  defstruct [:has_forum_channel, :time_zone]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [has_forum_channel: :boolean, time_zone: {:union, [:string, :null]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:has_forum_channel, :time_zone]
  end
end
