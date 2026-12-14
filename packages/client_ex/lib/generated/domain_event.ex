defmodule Janus.Client.DomainEvent do
  @moduledoc """
  Provides the type of a DomainEvent: one of its variants, told apart by their `type`
  """

  @type t ::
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
          | Janus.Client.RosterChanged.t()

  @doc false
  @spec __discriminator__() :: String.t()
  def __discriminator__, do: "type"

  @doc false
  @spec __variants__() :: %{String.t() => module()}
  def __variants__,
    do: %{
      "AttendanceConfirmed" => Janus.Client.AttendanceConfirmed,
      "AvailabilityChanged" => Janus.Client.AvailabilityChanged,
      "AvailabilitySubmitted" => Janus.Client.AvailabilitySubmitted,
      "DateChosen" => Janus.Client.DateChosen,
      "DatePollBumpDue" => Janus.Client.DatePollBumpDue,
      "DatePollClosed" => Janus.Client.DatePollClosed,
      "DatePollOpened" => Janus.Client.DatePollOpened,
      "EventArchived" => Janus.Client.EventArchived,
      "EventCancelled" => Janus.Client.EventCancelled,
      "EventDrafted" => Janus.Client.EventDrafted,
      "EventPublished" => Janus.Client.EventPublished,
      "EventRescheduled" => Janus.Client.EventRescheduled,
      "EventScheduled" => Janus.Client.EventScheduled,
      "EventTookPlace" => Janus.Client.EventTookPlace,
      "InterestDeclared" => Janus.Client.InterestDeclared,
      "ParticipantWithdrew" => Janus.Client.ParticipantWithdrew,
      "ParticipationDeclined" => Janus.Client.ParticipationDeclined,
      "PlaceSet" => Janus.Client.PlaceSet,
      "RosterChanged" => Janus.Client.RosterChanged
    }
end
