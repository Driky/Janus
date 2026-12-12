defmodule Server.EventPlanning.Application.RescheduleEvent do
  @moduledoc """
  Reschedules a scheduled event, for one of its organizers, moving its
  date to the schedule they state (see
  `Server.EventPlanning.Application.StatedSchedule`), and turns every
  participant Going back to Interested, since their confirmation was for
  the old date. It records `EventRescheduled`, then `RosterChanged` when
  anyone was Going, in the same transaction.
  """

  alias Server.EventPlanning.Application.StatedSchedule
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event, the acting Person and the schedule they state."
  @type input :: %{
          event_id: String.t(),
          acting_person_id: String.t(),
          schedule: StatedSchedule.t()
        }

  @typedoc "Why a reschedule was refused."
  @type error ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :not_scheduled
          | :already_took_place
          | :already_cancelled
          | {:invalid, field_path :: [atom(), ...], message :: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`, at `now`,
  the current instant.
  """
  @spec run(module(), module(), input(), DateTime.t()) :: {:ok, Event.t()} | {:error, error()}
  def run(events, participations, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, schedule} <- StatedSchedule.parse(input.schedule, now),
         {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id) do
      going = going(participations, event)

      with {:ok, rescheduled, recorded} <-
             Event.reschedule(event, schedule, acting_person_id, going),
           do: events.reschedule(rescheduled, event.schedule, going, recorded)
    end
  end

  # A draft the Person does not organize answers as a missing event would:
  # telling them apart would reveal it.
  defp may_see(event, acting_person_id) do
    if Event.visible_to?(event, acting_person_id), do: :ok, else: {:error, :not_found}
  end

  # No event has an ID that is no EventId.
  defp event_id(event_id) do
    case EventId.new(event_id) do
      {:ok, event_id} -> {:ok, event_id}
      {:error, {:invalid, _message}} -> {:error, :not_found}
    end
  end

  # The PersonIds of the participants Going, in the order they joined the
  # roster.
  defp going(participations, event),
    do: for(%{status: :going} = going <- participations.roster(event.id), do: going.person_id)
end
