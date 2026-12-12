defmodule Janus.Client.EventRoster do
  @moduledoc """
  Provides struct and type for a EventRoster
  """

  @type t :: %__MODULE__{roster: [Janus.Client.RosterParticipant.t()]}

  defstruct [:roster]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [roster: [{Janus.Client.RosterParticipant, :t}]]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:roster]
  end
end
