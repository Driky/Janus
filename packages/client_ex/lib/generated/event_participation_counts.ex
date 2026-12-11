defmodule Janus.Client.EventParticipationCounts do
  @moduledoc """
  Provides struct and type for a EventParticipationCounts
  """

  @type t :: %__MODULE__{going: integer, interested: integer}

  defstruct [:going, :interested]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [going: :integer, interested: :integer]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:going, :interested]
  end
end
