defmodule Server.EventPlanning.Application.ConfirmAttendance do
  @moduledoc """
  Confirms the acting Person's attendance at an event: a participant on
  its roster, Interested, becomes Going. It records `AttendanceConfirmed`,
  then `RosterChanged`, in the same transaction, as every change to the
  roster does (see `Server.EventPlanning.Domain.Participation`).
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event to confirm attendance at, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, Participation.t()} | {:error, term()}
  def run(events, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         do: confirm(participations, event, acting_person_id)
  end

  defp confirm(participations, event, person_id) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.confirm_attendance(event, person_id, current),
         do: store(participations, event, current, participation, recorded)
  end

  # A participant already Going records nothing, and nothing changes.
  defp store(_participations, _event, _current, participation, []), do: {:ok, participation}

  defp store(participations, event, current, participation, recorded) do
    case participations.update(participation, current.status, recorded) do
      :ok ->
        {:ok, participation}

      # Another change of the same participation stored first, between the
      # read above and this write, and recorded its own domain events: the
      # confirmation is decided again from the participation stored, which
      # answers one Going already with it, recording nothing.
      {:error, :status_changed} ->
        confirm(participations, event, participation.person_id)

      # The event was cancelled, or took place, since it was read.
      {:error, :no_longer_open} ->
        {:error, :no_longer_open}
    end
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # A draft the Person does not organize answers as a missing event would:
  # telling them apart would reveal it.
  defp may_see(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  defp current(participations, event_id, person_id) do
    case participations.fetch(event_id, person_id) do
      {:ok, participation} -> participation
      {:error, :not_found} -> nil
    end
  end
end
