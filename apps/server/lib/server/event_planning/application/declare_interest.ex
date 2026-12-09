defmodule Server.EventPlanning.Application.DeclareInterest do
  @moduledoc """
  Declares the acting Person's interest in an event: they join its
  roster, Interested. It records `InterestDeclared` in the same
  transaction, which the bot reads from the domain event stream to redraw
  the event's status card.
  """

  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc "The event to declare interest in, and the acting Person."
  @type input :: %{event_id: String.t(), acting_person_id: String.t()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, Participation.t()}
  def run(events, participations, input) do
    acting_person_id = PersonId.new!(input.acting_person_id)
    {:ok, event} = events.fetch(EventId.new!(input.event_id))
    {:ok, participation, recorded} = Participation.declare_interest(event, acting_person_id, nil)
    :ok = participations.add(participation, recorded)
    {:ok, participation}
  end
end
