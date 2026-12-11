defmodule Server.EventPlanning.Application.DeclineParticipation do
  @moduledoc """
  Declines the acting Person's participation in an event, Can't make it:
  they become Declined. It records `ParticipationDeclined` (see
  `Server.EventPlanning.Domain.Participation`).
  """

  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event to decline, and the acting Person."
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
         do: decline(participations, event, acting_person_id)
  end

  defp decline(participations, event, person_id) do
    current = current(participations, event.id, person_id)

    with {:ok, participation, recorded} <-
           Participation.decline_participation(event, person_id, current) do
      participations
      |> store(current, participation, recorded)
      |> stored(participations, event, participation)
    end
  end

  # A Person already Declined records nothing, and nothing changes: no
  # write is needed.
  defp store(_participations, _current, _participation, []), do: :ok

  defp store(participations, nil, participation, recorded),
    do: participations.add(participation, recorded)

  defp store(participations, current, participation, recorded),
    do: participations.update(participation, current.status, recorded)

  defp stored(:ok, _participations, _event, participation), do: {:ok, participation}

  # Another change of the same Person's participation stored first,
  # between the read above and this write, and recorded its own domain
  # events: another answer that stored their first participation, or
  # changed the one read. The decline is decided again from the
  # participation stored (see the moduledoc for why this ends).
  defp stored({:error, reason}, participations, event, participation)
       when reason in [:participation_exists, :status_changed],
       do: decline(participations, event, participation.person_id)

  # The event was cancelled, or took place, since it was read.
  defp stored({:error, :no_longer_open}, _participations, _event, _participation),
    do: {:error, :no_longer_open}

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
