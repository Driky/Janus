defmodule Janus.Client.RescheduleEventRequest do
  @moduledoc """
  Provides struct and type for a RescheduleEventRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          schedule: Janus.Client.DraftEventSchedule.t()
        }

  defstruct [:acting_person_id, :schedule]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, schedule: {Janus.Client.DraftEventSchedule, :t}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id, :schedule]
  end
end
