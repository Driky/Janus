defmodule Janus.Client.EventRescheduledData do
  @moduledoc """
  Provides struct and type for a EventRescheduledData
  """

  @type t :: %__MODULE__{
          event_id: String.t(),
          going_cleared_person_ids: [String.t()],
          person_id: String.t(),
          previous_schedule: Janus.Client.EventRescheduledDataPreviousSchedule.t(),
          schedule: Janus.Client.EventRescheduledDataSchedule.t()
        }

  defstruct [:event_id, :going_cleared_person_ids, :person_id, :previous_schedule, :schedule]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      event_id: {:string, "uuid"},
      going_cleared_person_ids: [string: "uuid"],
      person_id: {:string, "uuid"},
      previous_schedule: {Janus.Client.EventRescheduledDataPreviousSchedule, :t},
      schedule: {Janus.Client.EventRescheduledDataSchedule, :t}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :going_cleared_person_ids, :person_id, :previous_schedule, :schedule]
  end
end
