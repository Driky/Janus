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
      reschedule(events, participations, event, schedule, acting_person_id)
    end
  end

  defp reschedule(events, participations, event, schedule, acting_person_id) do
    going = going(participations, event)

    with {:ok, rescheduled, recorded} <-
           Event.reschedule(event, schedule, acting_person_id, going) do
      store(events, participations, event, rescheduled, going, recorded, acting_person_id)
    end
  end

  # The date it already has records nothing, and nothing changes, those
  # Going included. A write may have committed since the read above, such
  # as the forum post's record: read again, so the answer is never older
  # than the store, and ask the domain again, so a reschedule that a
  # cancel or the marking as took place overtook is refused as one made
  # after it would be. Events are never deleted, so it is found.
  defp store(events, _participations, _read, as_it_is, going, [], acting_person_id) do
    with {:ok, event} <- events.fetch(as_it_is.id),
         {:ok, _rescheduled, _recorded} <-
           Event.reschedule(event, as_it_is.schedule, acting_person_id, going) do
      {:ok, event}
    end
  end

  defp store(events, participations, read, rescheduled, going, recorded, acting_person_id) do
    case events.reschedule(rescheduled, read.schedule, going, recorded) do
      {:ok, stored} ->
        {:ok, stored}

      # Another write committed between the reads above and the write:
      # decided again from what is stored (see the moduledoc for why this
      # ends). Events are never deleted, so it is found; a repository that
      # answered it missing would find no event to reschedule either.
      {:error, :changed_since_read} ->
        case events.fetch(read.id) do
          {:ok, event} ->
            reschedule(events, participations, event, rescheduled.schedule, acting_person_id)

          {:error, :not_found} ->
            {:error, :not_found}
        end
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
