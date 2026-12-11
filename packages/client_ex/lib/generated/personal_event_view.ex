defmodule Janus.Client.PersonalEventView do
  @moduledoc """
  Provides struct and type for a PersonalEventView
  """

  @type t :: %__MODULE__{
          event: Janus.Client.Event.t(),
          participation_status: String.t() | nil,
          roster: [Janus.Client.RosterParticipant.t()]
        }

  defstruct [:event, :participation_status, :roster]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      event: {Janus.Client.Event, :t},
      participation_status:
        {:union, [{:enum, ["interested", "going", "declined", "withdrawn", nil]}, :null]},
      roster: [{Janus.Client.RosterParticipant, :t}]
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event, :participation_status, :roster]
  end
end
