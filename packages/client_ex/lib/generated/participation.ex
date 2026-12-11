defmodule Janus.Client.Participation do
  @moduledoc """
  Provides struct and type for a Participation
  """

  @type t :: %__MODULE__{event_id: String.t(), person_id: String.t(), status: String.t()}

  defstruct [:event_id, :person_id, :status]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      event_id: {:string, "uuid"},
      person_id: {:string, "uuid"},
      status: {:enum, ["interested", "going", "declined", "withdrawn"]}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :person_id, :status]
  end
end
