defmodule Server.EventPlanning.Application.FindEventsByName do
  @moduledoc """
  Finds the events of a Discord server whose title contains a name, as a
  reader may see them: what the bot suggests as a member types an
  event's name in `/event view`, so at most 25, the newest drafted, as
  Discord takes at most 25 suggestions, by EventId, a UUIDv7, which orders
  them by the millisecond they were drafted in. Which events a reader
  sees is the rule `Server.EventPlanning.Application.GetEvent` applies
  (`Server.EventPlanning.Domain.Event.visible_to?/2`): every published
  event, whatever its status, and the drafts, cancelled ones included,
  the reader organizes; a reader with no Person yet sees published events
  only. Each comes with the reader's participation in it, read for all of
  them at once. The name is matched whatever its case,
  without the whitespace around it, which a member types as it comes.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.
  """

  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  # Discord takes at most 25 choices in an autocomplete's answer.
  @limit 25

  @typedoc """
  The Discord server whose events to find, the reader, a Person or nil
  for one with no Person yet, and the name their titles must contain, nil
  when none is given, which, as an empty one, every title contains.
  """
  @type input :: %{
          discord_server_id: String.t(),
          acting_person_id: String.t() | nil,
          name: String.t() | nil
        }

  @typedoc "An event found, and the reader's participation in it, nil while they have none."
  @type entry :: %{event: Event.t(), participation: Participation.t() | nil}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, [entry()]}
  def run(events, participations, %{discord_server_id: discord_server_id} = input) do
    reader = if input.acting_person_id, do: PersonId.new!(input.acting_person_id)
    name = String.trim(input.name || "")
    found = events.find_by_title(DiscordServerId.new!(discord_server_id), reader, name, @limit)

    participation_by_event_id = participation_by_event_id(participations, reader, found)

    {:ok,
     Enum.map(found, &%{event: &1, participation: Map.get(participation_by_event_id, &1.id)})}
  end

  # A reader with no Person yet has no participation anywhere.
  defp participation_by_event_id(_participations, nil = _reader, _events), do: %{}

  defp participation_by_event_id(participations, reader, events) do
    reader
    |> participations.of_person(Enum.map(events, & &1.id))
    |> Map.new(&{&1.event_id, &1})
  end
end
