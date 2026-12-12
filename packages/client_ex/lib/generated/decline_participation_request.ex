defmodule Janus.Client.DeclineParticipationRequest do
  @moduledoc """
  Provides struct and type for a DeclineParticipationRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          expected_schedule_event_version: integer | nil
        }

  defstruct [:acting_person_id, :expected_schedule_event_version]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, expected_schedule_event_version: :integer]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id]
  end
end
