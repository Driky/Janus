defmodule Janus.Client.EventScheduledData do
  @moduledoc """
  Provides struct and type for a EventScheduledData
  """

  @type t :: %__MODULE__{
          event_id: String.t(),
          person_id: String.t() | nil,
          schedule: Janus.Client.EventScheduledDataSchedule.t()
        }

  defstruct [:event_id, :person_id, :schedule]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      event_id: {:string, "uuid"},
      person_id: {:union, [{:string, "uuid"}, :null]},
      schedule: {Janus.Client.EventScheduledDataSchedule, :t}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :person_id, :schedule]
  end
end
