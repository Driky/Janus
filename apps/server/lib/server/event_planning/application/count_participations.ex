defmodule Server.EventPlanning.Application.CountParticipations do
  @moduledoc """
  How many participants an event has in each status, as its readers see
  it beside the event: so far those Interested, those Going, the
  attendees, whose count is the headcount while plus-ones do not exist,
  and those Declined, who answered Can't make it. A participant who
  withdrew is counted in none of them: the status card counts who is
  coming, who may come and who said they cannot, and a withdrawal is told
  to the organizers apart. Removed joins them, or not, with the story that
  adds it.
  """

  alias Server.EventPlanning.Domain.EventId

  @typedoc "How many participants are in each status."
  @type counts :: %{
          interested: non_neg_integer(),
          going: non_neg_integer(),
          declined: non_neg_integer()
        }

  @doc """
  Runs the use case with `participations`, an implementation of
  `Server.EventPlanning.Domain.ParticipationRepository`, for the event
  `event_id`, an EventId read already.
  """
  @spec run(module(), String.t()) :: counts()
  def run(participations, event_id) do
    counts = participations.count_by_status(EventId.new!(event_id))

    # The repository leaves out a status nobody is in.
    %{
      interested: Map.get(counts, :interested, 0),
      going: Map.get(counts, :going, 0),
      declined: Map.get(counts, :declined, 0)
    }
  end
end
