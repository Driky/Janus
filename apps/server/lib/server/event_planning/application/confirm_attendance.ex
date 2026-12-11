defmodule Server.EventPlanning.Application.ConfirmAttendance do
  @moduledoc """
  Confirms the acting Person's attendance at an event: a participant on
  its roster, Interested, becomes Going. It records `AttendanceConfirmed`,
  then `RosterChanged`, in the same transaction, as every change to the
  roster does (see `Server.EventPlanning.Domain.Participation`).
  """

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

    with {:ok, event} <- events.fetch(EventId.new!(input.event_id)),
         current = current(participations, event.id, acting_person_id),
         {:ok, participation, recorded} <-
           Participation.confirm_attendance(event, acting_person_id, current),
         :ok <- participations.update(participation, current.status, recorded) do
      {:ok, participation}
    end
  end

  defp current(participations, event_id, person_id) do
    case participations.fetch(event_id, person_id) do
      {:ok, participation} -> participation
      {:error, :not_found} -> nil
    end
  end
end
