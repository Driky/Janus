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
         current = current(participations, event.id, acting_person_id),
         {:ok, participation, recorded} <-
           Participation.confirm_attendance(event, acting_person_id, current),
         :ok <- participations.update(participation, current.status, recorded) do
      {:ok, participation}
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
