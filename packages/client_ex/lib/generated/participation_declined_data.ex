defmodule Janus.Client.ParticipationDeclinedData do
  @moduledoc """
  Provides struct and type for a ParticipationDeclinedData
  """

  @type t :: %__MODULE__{event_id: String.t(), person_id: String.t()}

  defstruct [:event_id, :person_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [event_id: {:string, "uuid"}, person_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :person_id]
  end
end
