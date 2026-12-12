defmodule Janus.Client.EventListEntry do
  @moduledoc """
  Provides struct and type for a EventListEntry
  """

  @type t :: %__MODULE__{
          event_id: String.t(),
          mode: String.t(),
          participation_status: String.t() | nil,
          schedule: Janus.Client.EventSchedule.t() | nil,
          status: String.t(),
          title: String.t()
        }

  defstruct [:event_id, :mode, :participation_status, :schedule, :status, :title]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      event_id: {:string, "uuid"},
      mode: {:enum, ["fixed_date", "call_for_interest"]},
      participation_status:
        {:union, [{:enum, ["interested", "going", "declined", "withdrawn", nil]}, :null]},
      schedule: {:union, [{Janus.Client.EventSchedule, :t}, :null]},
      status:
        {:enum,
         [
           "draft",
           "gauging_interest",
           "picking_a_date",
           "scheduled",
           "took_place",
           "settling_up",
           "done",
           "cancelled"
         ]},
      title: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :mode, :participation_status, :schedule, :status, :title]
  end
end
