defmodule Janus.Client.AvailabilitySubmittedData do
  @moduledoc """
  Provides struct and type for a AvailabilitySubmittedData
  """

  @type t :: %__MODULE__{date_poll_id: String.t(), event_id: String.t(), person_id: String.t()}

  defstruct [:date_poll_id, :event_id, :person_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [date_poll_id: {:string, "uuid"}, event_id: {:string, "uuid"}, person_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:date_poll_id, :event_id, :person_id]
  end
end
