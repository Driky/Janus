defmodule Janus.Client.EventParticipationCounts do
  @moduledoc """
  Provides struct and type for a EventParticipationCounts
  """

  @type t :: %__MODULE__{declined: integer, going: integer, interested: integer}

  defstruct [:declined, :going, :interested]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [declined: :integer, going: :integer, interested: :integer]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:declined, :going, :interested]
  end
end
