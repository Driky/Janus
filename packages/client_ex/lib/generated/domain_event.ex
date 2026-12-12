defmodule Janus.Client.DomainEvent do
  @moduledoc """
  Provides the type of a DomainEvent: one of its variants, told apart by their `type`
  """

  @type t ::
          Janus.Client.AttendanceConfirmed.t()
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
