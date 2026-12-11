defmodule Server.EventPlanning.Application.GetPersonalEventViewTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetPersonalEventView
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.ParticipationFetchedBeforeInterest
  alias Server.EventPlanning.RosterReadBeforeInterest

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @viewer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @first_to_join_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @declined_first_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

  # The first to join sorts after the viewer by PersonId, so only the
  # order they joined in puts them first.
  test "gives the Person the event, their participation and the roster, in the order its participants joined it" do
    published = publish!()
    {:ok, first_to_join} = declare(published.id.value, @first_to_join_id)
    {:ok, viewer} = declare(published.id.value, @viewer_id)

    expected_view = %{
      event: published,
      participation: viewer,
      roster: [first_to_join, viewer]
    }

    result = view(published.id.value, @viewer_id)

    assert result == {:ok, expected_view}
  end

  # Going keeps a participant on the roster, in the place they took when
  # they joined: the first to join becomes Going only after the viewer
  # joined, and still comes first.
  test "lists the participants Going on the roster with those Interested, in the order they joined, and gives a Going Person their participation" do
    published = publish!()
    {:ok, _first_interested} = declare(published.id.value, @first_to_join_id)
    {:ok, _viewer_interested} = declare(published.id.value, @viewer_id)
    {:ok, first_to_join} = confirm(published.id.value, @first_to_join_id)
    {:ok, viewer} = confirm(published.id.value, @viewer_id)

    expected_view = %{
      event: published,
      participation: viewer,
      roster: [first_to_join, viewer]
    }

    result = view(published.id.value, @viewer_id)

    assert result == {:ok, expected_view}
  end

  # A decline stores a participation off the roster, which only declaring
  # interest later puts on it: the one who declined first sorts before
  # the viewer by PersonId, so only the order they joined in puts the
  # viewer first.
  test "lists a Person who declined before anyone joined in the place they took when they declared interest" do
    published = publish!()
    {:ok, _declined} = decline(published.id.value, @declined_first_id)
    {:ok, viewer} = declare(published.id.value, @viewer_id)
    {:ok, joined_last} = declare(published.id.value, @declined_first_id)

    expected_view = %{
      event: published,
      participation: viewer,
      roster: [viewer, joined_last]
    }

    result = view(published.id.value, @viewer_id)

    assert result == {:ok, expected_view}
  end

  # A participant who declines leaves the roster, and comes back the way
  # anyone joins: at its end. The one who came back joined first and
  # sorts before the viewer by PersonId, so only their return puts the
  # viewer first.
  test "lists a participant who declined and declared interest again from their return" do
    published = publish!()
    {:ok, _first_interested} = declare(published.id.value, @declined_first_id)
    {:ok, viewer} = declare(published.id.value, @viewer_id)
    {:ok, _declined} = decline(published.id.value, @declined_first_id)
    {:ok, came_back} = declare(published.id.value, @declined_first_id)

    expected_view = %{
      event: published,
      participation: viewer,
      roster: [viewer, came_back]
    }

    result = view(published.id.value, @viewer_id)

    assert result == {:ok, expected_view}
  end

  # Only Interested puts a Person on the roster: the view still shows
  # the event to one who has not clicked it.
  test "gives a Person with no participation in the event none" do
    published = publish!()
    {:ok, first_to_join} = declare(published.id.value, @first_to_join_id)
    expected_view = %{event: published, participation: nil, roster: [first_to_join]}

    result = view(published.id.value, @viewer_id)

    assert result == {:ok, expected_view}
  end

  # The view reads the roster and the Person's participation apart, with
  # no transaction: an Interested click can commit between the two, so
  # one read finds no participation while the roster lists the Person.
  # The roster decides, so the view never shows the Person on the roster
  # yet says they are not on it.
  test "gives a Person on the roster their participation from it, even when another read finds none" do
    published = publish!()
    {:ok, viewer} = declare(published.id.value, @viewer_id)
    expected_view = %{event: published, participation: viewer, roster: [viewer]}

    result =
      GetPersonalEventView.run(EctoEventRepository, ParticipationFetchedBeforeInterest, %{
        event_id: published.id.value,
        acting_person_id: @viewer_id
      })

    assert result == {:ok, expected_view}
  end

  # The other way round: the roster is read before an Interested click
  # commits and the Person's participation after it. The roster still
  # decides, so the view never says the Person is Interested yet leaves
  # them off the roster.
  test "gives a Person off the roster no participation that would put them on it, even when another read finds one" do
    published = publish!()
    {:ok, _viewer} = declare(published.id.value, @viewer_id)
    expected_view = %{event: published, participation: nil, roster: []}

    result =
      GetPersonalEventView.run(EctoEventRepository, RosterReadBeforeInterest, %{
        event_id: published.id.value,
        acting_person_id: @viewer_id
      })

    assert result == {:ok, expected_view}
  end

  # As for reading the event: telling a hidden draft apart from a missing
  # event would reveal it.
  test "finds no event for a Person reading a draft they do not organize" do
    draft = draft!()

    result = view(draft.id.value, @viewer_id)

    assert result == {:error, :not_found}
  end

  defp view(event_id, person_id) do
    GetPersonalEventView.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp confirm(event_id, person_id) do
    ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp decline(event_id, person_id) do
    DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp declare(event_id, person_id) do
    DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  # A draft by the organizer, published in its Discord server's forum
  # channel: Scheduled.
  defp publish! do
    draft = draft!()

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  # A draft by the organizer, private to them.
  defp draft! do
    {:ok, draft, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    draft
  end
end
