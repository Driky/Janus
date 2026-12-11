defmodule Server.EventPlanning.Application.ListEvents do
  @moduledoc """
  Lists the events of a Discord server as a Person may see them, a page
  at a time: the event list `/events` shows, newest drafted first, by
  EventId, a UUIDv7, which orders them by the millisecond they were
  drafted in.

  Whether the acting Person exists is not checked here: the web layer asks
  the Identity and Access context before it calls this use case, so the
  acting Person's ID is trusted to be a PersonId.
  """

  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId

  @typedoc """
  The Discord server whose events to list, the reader, a Person, and
  which page: the first, or the events right after an EventId (older
  ones) or right before it (newer ones), each given as its string.
  """
  @type input :: %{
          discord_server_id: String.t(),
          acting_person_id: String.t(),
          page: :first | {:older_than, String.t()} | {:newer_than, String.t()}
        }

  @typedoc "An event listed, and the reader's participation in it, nil while they have none."
  @type entry :: %{event: Event.t(), participation: Participation.t() | nil}

  @typedoc """
  A page of the list, newest drafted first, and whether events the reader
  may see lie beyond it on either side.
  """
  @type page :: %{entries: [entry()], has_older: boolean(), has_newer: boolean()}

  @limit 25

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, and `participations`,
  one of `Server.EventPlanning.Domain.ParticipationRepository`.
  """
  @spec run(module(), module(), input()) :: {:ok, page()}
  def run(events, participations, input) do
    reader = PersonId.new!(input.acting_person_id)

    page =
      events.list_page(
        DiscordServerId.new!(input.discord_server_id),
        reader,
        page(input.page),
        @limit
      )

    # The reader's participations in the page's events, read at once.
    participation_by_event_id =
      reader
      |> participations.of_person(Enum.map(page.events, & &1.id))
      |> Map.new(&{&1.event_id, &1})

    {:ok,
     %{
       entries:
         Enum.map(
           page.events,
           &%{event: &1, participation: Map.get(participation_by_event_id, &1.id)}
         ),
       has_older: page.has_older,
       has_newer: page.has_newer
     }}
  end

  defp page(:first), do: :first
  defp page({:older_than, event_id}), do: {:older_than, EventId.new!(event_id)}
  defp page({:newer_than, event_id}), do: {:newer_than, EventId.new!(event_id)}
end
