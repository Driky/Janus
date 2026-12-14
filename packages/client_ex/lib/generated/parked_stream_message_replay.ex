defmodule Janus.Client.ParkedStreamMessageReplay do
  @moduledoc """
  Provides struct and type for a ParkedStreamMessageReplay
  """

  @type t :: %__MODULE__{
          domain_event:
            Janus.Client.AttendanceConfirmed.t()
            | Janus.Client.AvailabilityChanged.t()
            | Janus.Client.AvailabilitySubmitted.t()
            | Janus.Client.DateChosen.t()
            | Janus.Client.DatePollBumpDue.t()
            | Janus.Client.DatePollClosed.t()
            | Janus.Client.DatePollOpened.t()
            | Janus.Client.EventArchived.t()
            | Janus.Client.EventCancelled.t()
            | Janus.Client.EventDrafted.t()
            | Janus.Client.EventPublished.t()
            | Janus.Client.EventRescheduled.t()
            | Janus.Client.EventScheduled.t()
            | Janus.Client.EventTookPlace.t()
            | Janus.Client.InterestDeclared.t()
            | Janus.Client.ParticipantWithdrew.t()
            | Janus.Client.ParticipationDeclined.t()
            | Janus.Client.PlaceSet.t()
            | Janus.Client.RosterChanged.t(),
          position: String.t(),
          replay: integer
        }

  defstruct [:domain_event, :position, :replay]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      domain_event:
        {:union,
         [
           {Janus.Client.AttendanceConfirmed, :t},
           {Janus.Client.AvailabilityChanged, :t},
           {Janus.Client.AvailabilitySubmitted, :t},
           {Janus.Client.DateChosen, :t},
           {Janus.Client.DatePollBumpDue, :t},
           {Janus.Client.DatePollClosed, :t},
           {Janus.Client.DatePollOpened, :t},
           {Janus.Client.EventArchived, :t},
           {Janus.Client.EventCancelled, :t},
           {Janus.Client.EventDrafted, :t},
           {Janus.Client.EventPublished, :t},
           {Janus.Client.EventRescheduled, :t},
           {Janus.Client.EventScheduled, :t},
           {Janus.Client.EventTookPlace, :t},
           {Janus.Client.InterestDeclared, :t},
           {Janus.Client.ParticipantWithdrew, :t},
           {Janus.Client.ParticipationDeclined, :t},
           {Janus.Client.PlaceSet, :t},
           {Janus.Client.RosterChanged, :t}
         ]},
      position: :string,
      replay: :integer
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:domain_event, :position, :replay]
  end
end
