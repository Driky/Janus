defmodule Server.EventPlanning.Application.SetDate do
  @moduledoc """
  Sets the date of an event, for one of its organizers, fixing it for
  good: the event becomes scheduled with the schedule they state. It
  records `EventScheduled` in the same transaction, which the bot reads
  from the domain event stream to draw the event's post and ask everyone
  interested to confirm.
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

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant.
  """
  @spec run(module(), input(), DateTime.t()) :: {:ok, Event.t()} | {:error, term()}
  def run(events, input, now) do
    acting_person_id = PersonId.new!(input.acting_person_id)

    with {:ok, schedule} <- StatedSchedule.parse(input.schedule, now),
         {:ok, event_id} <- event_id(input.event_id),
         {:ok, event} <- events.fetch(event_id),
         :ok <- may_see(event, acting_person_id),
         {:ok, scheduled, recorded} <- Event.set_date(event, schedule, acting_person_id) do
      store(events, scheduled, recorded, acting_person_id)
    end
  end

  defp store(events, scheduled, recorded, acting_person_id) do
    case events.set_date(scheduled, recorded) do
      {:ok, stored} -> {:ok, stored}
      {:error, :date_not_settable} -> as_it_is(events, scheduled, acting_person_id)
    end
  end

  # Another set date, a cancel or any other write that moved the status
  # on committed between the read above and the write: read again, the
  # set is refused as the event now says. An event never goes back to
  # gauging interest or picking a date, so the domain refuses it. Events
  # are never deleted, so it is found; a repository that answered it
  # missing would find no event to set the date of either.
  defp as_it_is(events, scheduled, acting_person_id) do
    case events.fetch(scheduled.id) do
      {:ok, event} ->
        case Event.set_date(event, scheduled.schedule, acting_person_id) do
          {:error, reason} -> {:error, reason}
        end

      {:error, :not_found} ->
        {:error, :not_found}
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
end
