defmodule Server.EventPlanning.Infrastructure.EctoParticipationRepositoryTest do
  use Server.DataCase, async: true

  import Server.EventVersionsFixture
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.Domain.AttendanceConfirmed
  alias Server.EventPlanning.Domain.InterestDeclared
  alias Server.EventPlanning.Domain.ParticipantWithdrew
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.RosterChanged
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @person_id PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")

  test "advances the Event version by one per domain event of an added participation" do
    event = publish!()
    participation = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    recorded = [
      %InterestDeclared{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    expected_versions = {4, [1, 2, 3, 4]}

    :ok = EctoParticipationRepository.add(participation, recorded)

    assert versions(event.id.value) == expected_versions
  end

  test "advances the Event version by one per domain event of a participation's change of status" do
    event = publish!()
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    confirmed = [
      %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    expected_versions = {6, [1, 2, 3, 4, 5, 6]}

    :ok =
      EctoParticipationRepository.update(%{interested | status: :going}, :interested, confirmed)

    assert versions(event.id.value) == expected_versions
  end

  # A declaration of interest reads the event before it stores the
  # participation: a cancel committed in between must not let the
  # participation and its domain events land on an event that is off.
  test "refuses to add a participation to an event cancelled since it was read, storing and recording nothing" do
    event = publish!()

    {:ok, _cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    participation = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    recorded = [
      %InterestDeclared{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    expected_outbox_types = ["EventDrafted", "EventPublished", "EventCancelled"]

    result = EctoParticipationRepository.add(participation, recorded)

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id),
            Repo.all(from row in OutboxRow, order_by: row.sequence, select: row.type)} ==
             {{:error, :no_longer_open}, {:error, :not_found}, expected_outbox_types}
  end

  # A confirmation of attendance reads the event before it stores the
  # change: a cancel committed in between must not let Going and its
  # domain events land on an event that is off.
  test "refuses to update a participation to Going in an event cancelled since it was read, storing and recording nothing" do
    event = publish!()
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    {:ok, _cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    going = %{interested | status: :going}

    recorded = [
      %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    expected_outbox_types = [
      "EventDrafted",
      "EventPublished",
      "InterestDeclared",
      "RosterChanged",
      "EventCancelled"
    ]

    result = EctoParticipationRepository.update(going, :interested, recorded)

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id), outbox_types()} ==
             {{:error, :no_longer_open}, {:ok, interested}, expected_outbox_types}
  end

  # A confirmation of attendance reads the event before it stores the
  # change: the scheduler marking the event took place in between must not
  # let Going and its domain events land on an event that is over.
  test "refuses to update a participation to Going in an event marked took place since it was read, storing and recording nothing" do
    event = publish!()
    after_its_end = ~U[2027-06-12 22:00:00Z]
    batch_size = 10
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    %{failed: []} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
    going = %{interested | status: :going}

    recorded = [
      %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    expected_outbox_types = [
      "EventDrafted",
      "EventPublished",
      "InterestDeclared",
      "RosterChanged",
      "EventTookPlace"
    ]

    result = EctoParticipationRepository.update(going, :interested, recorded)

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id), outbox_types()} ==
             {{:error, :no_longer_open}, {:ok, interested}, expected_outbox_types}
  end

  # A Going participant clicking Interested is read before the change is
  # stored: a cancel committed in between must not let Interested and its
  # domain events land on an event that is off.
  test "refuses to update a participation from Going back to Interested in an event cancelled since it was read, storing and recording nothing" do
    event = publish!()
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}
    going = %{interested | status: :going}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    :ok =
      EctoParticipationRepository.update(going, :interested, [
        %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    {:ok, _cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    recorded = [
      %InterestDeclared{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    expected_outbox_types = [
      "EventDrafted",
      "EventPublished",
      "InterestDeclared",
      "RosterChanged",
      "AttendanceConfirmed",
      "RosterChanged",
      "EventCancelled"
    ]

    result = EctoParticipationRepository.update(interested, :going, recorded)

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id), outbox_types()} ==
             {{:error, :no_longer_open}, {:ok, going}, expected_outbox_types}
  end

  # Two changes of one participation race: each reads it in the same
  # status, and only the first to store may change it from there, so the
  # second records no domain event for a change that did not happen.
  test "refuses to update a participation no longer in the status it was read in, storing and recording nothing" do
    event = publish!()
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}
    going = %{interested | status: :going}

    confirmed = [
      %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    :ok = EctoParticipationRepository.update(going, :interested, confirmed)
    expected_outbox_types = outbox_types()

    result = EctoParticipationRepository.update(going, :interested, confirmed)

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id), outbox_types()} ==
             {{:error, :status_changed}, {:ok, going}, expected_outbox_types}
  end

  # A Going decided from a read of the event before a reschedule committed:
  # the write checks the number of the date under the event row's lock, so
  # Going never lands on a date the member never saw.
  test "refuses to update a participation to Going once the date it was decided for changed, storing and recording nothing" do
    event = publish!()
    published_version = 2
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    reschedule!(event)

    recorded = [
      %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    result =
      EctoParticipationRepository.update(%{interested | status: :going}, :interested, recorded,
        seen_schedule_event_version: published_version
      )

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id),
            "AttendanceConfirmed" in outbox_types()} ==
             {{:error, :date_changed}, {:ok, interested}, false}
  end

  # A Going from a button with no number, decided from a read of the event
  # before its first reschedule committed: the button was drawn for the
  # date publishing set, which the write sees changed under the event
  # row's lock.
  test "refuses to update a participation to Going from a button with no number once the date changed since publishing, storing and recording nothing" do
    event = publish!()
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    reschedule!(event)

    recorded = [
      %AttendanceConfirmed{event_id: event.id, person_id: @person_id},
      %RosterChanged{event_id: event.id}
    ]

    result =
      EctoParticipationRepository.update(%{interested | status: :going}, :interested, recorded,
        seen_schedule_event_version: nil
      )

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id),
            "AttendanceConfirmed" in outbox_types()} ==
             {{:error, :date_changed}, {:ok, interested}, false}
  end

  # Interested answers no date: whoever is interested in the event is
  # interested in it whatever date it moves to, so its write names none
  # and lands after the date changed as it did before.
  test "adds a participation decided for no date once the date changed since publishing" do
    event = publish!()
    reschedule!(event)
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}

    result =
      EctoParticipationRepository.add(
        interested,
        [
          %InterestDeclared{event_id: event.id, person_id: @person_id},
          %RosterChanged{event_id: event.id}
        ],
        []
      )

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id)} ==
             {:ok, {:ok, interested}}
  end

  # The same for leaving: a withdrawal is from the event, not from a date.
  test "updates a participation to a status decided for no date once the date changed since publishing" do
    event = publish!()
    interested = %Participation{event_id: event.id, person_id: @person_id, status: :interested}
    withdrawn = %{interested | status: :withdrawn}

    :ok =
      EctoParticipationRepository.add(interested, [
        %InterestDeclared{event_id: event.id, person_id: @person_id},
        %RosterChanged{event_id: event.id}
      ])

    reschedule!(event)

    result =
      EctoParticipationRepository.update(
        withdrawn,
        :interested,
        [
          %ParticipantWithdrew{event_id: event.id, person_id: @person_id},
          %RosterChanged{event_id: event.id}
        ],
        []
      )

    assert {result, EctoParticipationRepository.fetch(event.id, @person_id)} ==
             {:ok, {:ok, withdrawn}}
  end

  # The organizer moves the event a week later.
  defp reschedule!(event) do
    {:ok, _rescheduled} =
      RescheduleEvent.run(
        EctoEventRepository,
        EctoParticipationRepository,
        %{
          event_id: event.id.value,
          acting_person_id: @organizer_id,
          schedule: %{
            starts_at_local: "2027-06-19T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )
  end

  defp outbox_types,
    do: Repo.all(from row in OutboxRow, order_by: row.sequence, select: row.type)

  defp publish! do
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

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end
end
