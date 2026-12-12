defmodule ServerWeb.EventBody do
  @moduledoc """
  The `Event` of the API spec, a contract of its own, mapped field by
  field from the domain's event, for every operation that answers one.

  Event Planning knows Persons by PersonId only: Identity says who they
  are. Whether the event is frozen comes from the domain events platform,
  which holds back its domain events, not from Event Planning. The web
  layer asks each, so none calls another.
  """

  require Logger

  alias Server.DomainEvents.FrozenEvents
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.Schedule
  alias Server.Identity.Domain.Person

  @doc """
  The `EventListEntry` body of an event listed, with the reader's
  participation in it, nil while they have none.
  """
  @spec event_list_entry(%{event: Event.t(), participation: Participation.t() | nil}) :: map()
  def event_list_entry(%{event: event, participation: participation}) do
    %{
      event_id: event.id.value,
      title: event.title.value,
      status: Atom.to_string(event.status),
      mode: Atom.to_string(event.mode),
      schedule: schedule(event),
      participation_status: participation_status(participation)
    }
  end

  defp participation_status(nil), do: nil
  defp participation_status(participation), do: Atom.to_string(participation.status)

  @doc "The `Event` body of `event`."
  @spec event(Event.t()) :: map()
  def event(%Event{} = event) do
    %{
      event_id: event.id.value,
      discord_server_id: event.discord_server_id.value,
      status: Atom.to_string(event.status),
      title: event.title.value,
      description: event.description.value,
      mode: Atom.to_string(event.mode),
      schedule: schedule(event),
      schedule_event_version: event.schedule_event_version,
      place: event.place && event.place.value,
      forum_post: forum_post_body(event.forum_post),
      organizer_ids: Enum.map(event.organizer_ids, & &1.value),
      organizers: organizers(event.id.value, event.organizer_ids),
      participation_counts: Server.EventPlanning.participation_counts(event.id.value),
      frozen: FrozenEvents.frozen?(event.id.value)
    }
  end

  # Identity says who the organizers are, in the same order. A web-only
  # Person has no Discord account. A PersonId no Person has any more (a
  # merge of two Persons will leave one gone) stays in organizer_ids and
  # is left out here, logged, so the event is still answered.
  defp organizers(event_id, organizer_ids) do
    person_ids = Enum.map(organizer_ids, & &1.value)
    persons = Server.Identity.persons(person_ids)
    warn_of_gone_organizers(event_id, person_ids -- Enum.map(persons, & &1.id.value))

    Enum.map(persons, &person/1)
  end

  @doc """
  The Person `person` as the API names them beside an event: their
  PersonId, display name and Discord user ID, nil for a Person with no
  Discord account (a web-only Person).
  """
  @spec person(Person.t()) :: map()
  def person(%Person{} = person) do
    %{
      person_id: person.id.value,
      display_name: person.display_name.value,
      discord_user_id: discord_user_id(Person.discord_account(person))
    }
  end

  @doc """
  The `RosterParticipant` bodies of `participations`, the roster of the
  event `event_id`, in its order. Identity says who the participants are:
  a PersonId no Person has any more (a merge of two Persons will leave one
  gone) is left out here, logged, so the roster is still answered.
  """
  @spec roster(String.t(), [Participation.t()]) :: [map()]
  def roster(event_id, participations) do
    status_by_person_id = Map.new(participations, &{&1.person_id.value, &1.status})
    person_ids = Enum.map(participations, & &1.person_id.value)
    persons = Server.Identity.persons(person_ids)
    warn_of_gone_participants(event_id, person_ids -- Enum.map(persons, & &1.id.value))

    Enum.map(persons, fn person ->
      person
      |> person()
      |> Map.put(:status, Atom.to_string(Map.fetch!(status_by_person_id, person.id.value)))
    end)
  end

  defp warn_of_gone_participants(_event_id, []), do: :ok

  defp warn_of_gone_participants(event_id, gone) do
    Logger.warning(
      "Event #{event_id} has participants on its roster no Person has any more, left out " <>
        "of its roster: " <> Enum.join(gone, ", ")
    )
  end

  defp warn_of_gone_organizers(_event_id, []), do: :ok

  defp warn_of_gone_organizers(event_id, gone) do
    Logger.warning(
      "Event #{event_id} names organizers no Person has any more, left out of its " <>
        "organizers: " <> Enum.join(gone, ", ")
    )
  end

  defp discord_user_id(nil), do: nil
  defp discord_user_id(account), do: account.user_id.value

  defp forum_post_body(nil), do: nil

  defp forum_post_body(forum_post) do
    %{
      forum_channel_id: forum_post.forum_channel_id.value,
      post_id: forum_post.post_id && forum_post.post_id.value
    }
  end

  @doc """
  The `EventSchedule` body of the schedule of `event`, with whether its
  date is tentative, null for an event with no start yet.
  """
  @spec schedule(Event.t()) ::
          %{
            starts_at: String.t(),
            ends_at: String.t(),
            time_zone: String.t(),
            duration_minutes: pos_integer(),
            tentative: boolean()
          }
          | nil
  def schedule(%Event{schedule: nil}), do: nil

  def schedule(%Event{schedule: schedule} = event) do
    %{
      starts_at: DateTime.to_iso8601(schedule.starts_at),
      ends_at: DateTime.to_iso8601(Schedule.ends_at(schedule)),
      time_zone: schedule.time_zone.name,
      duration_minutes: schedule.duration.minutes,
      tentative: Event.tentative_date?(event)
    }
  end
end
