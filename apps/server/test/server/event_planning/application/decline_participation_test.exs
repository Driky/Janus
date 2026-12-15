defmodule Server.EventPlanning.Application.DeclineParticipationTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository
  alias Server.EventPlanning.LateParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # A Person who never clicked Interested tells the organizers they are not
  # coming: they become a participant, Declined, and since they never were
  # on the roster, no RosterChanged is recorded.
  test "stores a Person with no participation Declined and records ParticipationDeclined only" do
    event_id = publish!()

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :declined
    }

    expected_recorded = [
      {"ParticipationDeclined", %{"event_id" => event_id, "person_id" => @person_id}}
    ]

    result = decline(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded()} ==
             {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
  end

  # A participant on the roster who says they are not coming leaves it: the
  # status change and its domain events commit together, so the bot
  # redraws the status card from a roster without them.
  for {label, answers} <- [
        {"an Interested participant", [DeclareInterest]},
        {"a Going participant", [DeclareInterest, ConfirmAttendance]}
      ] do
    test "stores #{label} Declined and records ParticipationDeclined, then RosterChanged" do
      event_id = publish!()
      answer!(unquote(answers), event_id, @person_id)

      expected_participation = %Participation{
        event_id: EventId.new!(event_id),
        person_id: PersonId.new!(@person_id),
        status: :declined
      }

      expected_recorded = [
        {"ParticipationDeclined", %{"event_id" => event_id, "person_id" => @person_id}},
        {"RosterChanged", %{"event_id" => event_id}}
      ]

      already_recorded = length(recorded())

      result = decline(event_id, @person_id)

      assert {result,
              EctoParticipationRepository.fetch(
                EventId.new!(event_id),
                PersonId.new!(@person_id)
              ), Enum.drop(recorded(), already_recorded)} ==
               {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
    end
  end

  # A repeat click is answered as the first one was, and the bot hears of
  # the decline once.
  test "answers a Person who declines again with their participation, recording nothing more" do
    event_id = publish!()
    {:ok, first} = decline(event_id, @person_id)
    expected_recorded_count = 1

    result = decline(event_id, @person_id)

    assert {result, length(recorded())} == {{:ok, first}, expected_recorded_count}
  end

  # A draft is private to its organizers, as for declaring interest:
  # anyone else gets what a missing event gets, since telling them apart
  # would reveal it. The API spec takes any UUID, and EventIds are UUIDv7s
  # only.
  for {label, arrangement} <- [
        {"a draft the Person does not organize", :draft},
        {"an ID no event has", :no_event},
        {"a UUID of another version, which no event has", :other_version}
      ] do
    test "finds no event for #{label}, recording nothing" do
      event_id = event_id(unquote(arrangement))
      expected_recorded = []

      result = decline(event_id, @person_id)

      assert {result, recorded()} == {{:error, :not_found}, expected_recorded}
    end
  end

  # The event's own refusals, in the order the domain checks them: a draft
  # its organizer sees (only the API lets them ask, a draft has no post),
  # and an event cancelled after the Person joined it.
  for {label, arrangement, expected_reason} <- [
        {"a draft its organizer sees", :own_draft, :not_published},
        {"an event cancelled after the Person declared interest", :cancelled, :no_longer_open}
      ] do
    test "refuses a decline in #{label} as #{expected_reason}, recording no ParticipationDeclined" do
      {event_id, person_id} = arrange(unquote(arrangement))
      expected_reason = unquote(expected_reason)

      result = decline(event_id, person_id)

      assert {result, declined()} == {{:error, expected_reason}, []}
    end
  end

  # A reschedule commits between this decline's read of the event, at the
  # date the button was drawn for, and its write: the write checks the
  # date again under the event row's lock.
  test "refuses a decline from a button drawn for the date read once a reschedule committed before the write, recording no ParticipationDeclined" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    published_version = 2

    LateParticipationRepository.compete_before_update(fn -> reschedule!(event_id) end)

    result = decline_late(event_id, @person_id, published_version)

    assert {result, declined()} == {{:error, :date_changed}, []}
  end

  # The same for a Person with no participation: their Declined
  # participation is inserted only while the event, locked, still has the
  # date their button was drawn for.
  test "refuses a first decline from a button drawn for the date read once a reschedule committed before the insert, storing and recording nothing" do
    event_id = publish!()
    published_version = 2

    LateParticipationRepository.compete_before_add(fn -> reschedule!(event_id) end)

    result = decline_late(event_id, @person_id, published_version)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            declined()} == {{:error, :date_changed}, {:error, :not_found}, []}
  end

  # A Can't make it button drawn for the date publishing fixed, clicked
  # once the event was rescheduled: the member answered for a date the
  # event no longer has, so nothing is recorded for the new one.
  test "refuses a decline from a button drawn for a date the event no longer has as date changed, recording no ParticipationDeclined" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    published_version = 2
    reschedule!(event_id)

    result = decline(event_id, @person_id, published_version)

    assert {result, declined()} == {{:error, :date_changed}, []}
  end

  # The event is read, open, before the participation repository's
  # transaction opens; a cancel committed in between is caught by the
  # write, which checks the status again under a lock on the event's row.
  test "refuses a decline in an event cancelled between its read and the write as no longer open, recording no ParticipationDeclined" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    expected_declined = []

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _cancelled} =
        CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id
        })
    end)

    result = decline_late(event_id, @person_id)

    assert {result, declined()} == {{:error, :no_longer_open}, expected_declined}
  end

  # The same for a Person with no participation: their Declined
  # participation is inserted only while the event, locked, still takes a
  # decline.
  test "refuses a first decline in an event cancelled between its read and the insert as no longer open, storing and recording nothing" do
    event_id = publish!()
    expected_declined = []

    LateParticipationRepository.compete_before_add(fn ->
      {:ok, _cancelled} =
        CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id
        })
    end)

    result = decline_late(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            declined()} ==
             {{:error, :no_longer_open}, {:error, :not_found}, expected_declined}
  end

  # The scheduler marking the event took place, committed between the
  # decline's read of the event and its write, is caught the same way.
  test "refuses a decline in an event marked took place between its read and the write as no longer open, recording no ParticipationDeclined" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    after_its_end = ~U[2027-06-12 22:00:00Z]
    batch_size = 10
    expected_declined = []

    LateParticipationRepository.compete_before_update(fn ->
      %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
    end)

    result = decline_late(event_id, @person_id)

    assert {result, declined()} == {{:error, :no_longer_open}, expected_declined}
  end

  # The same for a Person with no participation: their Declined
  # participation is not inserted once the event, locked, took place.
  test "refuses a first decline in an event marked took place between its read and the insert as no longer open, storing and recording nothing" do
    event_id = publish!()
    after_its_end = ~U[2027-06-12 22:00:00Z]
    batch_size = 10
    expected_declined = []

    LateParticipationRepository.compete_before_add(fn ->
      %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
    end)

    result = decline_late(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            declined()} ==
             {{:error, :no_longer_open}, {:error, :not_found}, expected_declined}
  end

  # Two declines of one participant race: the other stores Declined
  # between this one's read of the participation, Interested, and its
  # write, which then changes nothing. Decided again from the participation
  # stored, this one is answered Declined, and the bot hears of it once.
  test "answers a decline that lost the race to another with the participant Declined, recording nothing more" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :declined
    }

    expected_declined_count = 1

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _declined} = decline(event_id, @person_id)
    end)

    result = decline_late(event_id, @person_id)

    assert {result, length(declined())} ==
             {{:ok, expected_participation}, expected_declined_count}
  end

  # A Person with no participation clicks Can't make it twice at once, or
  # the bot and the web app: the other stores their participation Declined
  # between this one's read, none, and its insert, which then stores
  # nothing. Decided again from the participation stored, this one is
  # answered Declined, and the bot hears of it once.
  test "answers a first decline that lost the race to another with the Person Declined, recording nothing more" do
    event_id = publish!()

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :declined
    }

    expected_declined_count = 1

    LateParticipationRepository.compete_before_add(fn ->
      {:ok, _declined} = decline(event_id, @person_id)
    end)

    result = decline_late(event_id, @person_id)

    assert {result, length(declined())} ==
             {{:ok, expected_participation}, expected_declined_count}
  end

  # A Person with no participation clicks Interested and Can't make it at
  # once: the declaration stores them Interested between this decline's
  # read, none, and its insert, which then stores nothing. Decided again
  # from the participation stored, the decline takes them off the roster,
  # so the bot hears of both answers, each with its RosterChanged.
  test "declines a Person whose first decline lost the race to their first declaration of interest, recording ParticipationDeclined, then RosterChanged" do
    event_id = publish!()

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :declined
    }

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}},
      {"ParticipationDeclined", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    LateParticipationRepository.compete_before_add(fn ->
      answer!([DeclareInterest], event_id, @person_id)
    end)

    result = decline_late(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded()} ==
             {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
  end

  # A participant clicks Withdraw on the Overview tab and Can't make it on
  # the status card at once: the withdrawal stores them Withdrawn between
  # this decline's read, Interested, and its write, which then changes
  # nothing. Decided again from the participation stored, the decline is
  # refused, and the withdrawal stands.
  test "refuses a decline that lost the race to the participant's withdrawal as withdrawn, recording no ParticipationDeclined" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    expected_declined = []

    LateParticipationRepository.compete_before_update(fn ->
      answer!([WithdrawParticipation], event_id, @person_id)
    end)

    result = decline_late(event_id, @person_id)

    assert {result, declined()} == {{:error, :withdrawn}, expected_declined}
  end

  defp arrange(:own_draft), do: {draft!(:fixed_date).id.value, @organizer_id}

  defp arrange(:cancelled) do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)

    {:ok, _cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: @organizer_id
      })

    {event_id, @person_id}
  end

  defp event_id(:draft), do: draft!(:fixed_date).id.value
  defp event_id(:no_event), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:other_version), do: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

  defp decline(event_id, person_id) do
    DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp decline(event_id, person_id, expected_schedule_event_version) do
    DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id,
      expected_schedule_event_version: expected_schedule_event_version
    })
  end

  # The organizer moves the event a week later.
  defp reschedule!(event_id) do
    {:ok, _rescheduled} =
      RescheduleEvent.run(
        EctoEventRepository,
        EctoParticipationRepository,
        %{
          event_id: event_id,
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

  # A decline whose write is preceded by the competing write given to
  # LateParticipationRepository.
  defp decline_late(event_id, person_id) do
    DeclineParticipation.run(EctoEventRepository, LateParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp decline_late(event_id, person_id, expected_schedule_event_version) do
    DeclineParticipation.run(EctoEventRepository, LateParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id,
      expected_schedule_event_version: expected_schedule_event_version
    })
  end

  # The Person's RSVP answers before the decline, each through its use case.
  defp answer!(use_cases, event_id, person_id) do
    for use_case <- use_cases do
      {:ok, _participation} =
        use_case.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end
  end

  # The domain events an RSVP answer records, in the outbox, oldest first;
  # drafting and publishing record others.
  defp recorded do
    Repo.all(
      from row in OutboxRow,
        where:
          row.type in [
            "InterestDeclared",
            "AttendanceConfirmed",
            "ParticipationDeclined",
            "RosterChanged"
          ],
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
  end

  # The ParticipationDeclined rows of the outbox.
  defp declined do
    Repo.all(
      from row in OutboxRow, where: row.type == "ParticipationDeclined", select: row.payload
    )
  end

  # A draft by the organizer in `mode`, published in its Discord server's
  # forum channel: a fixed date is Scheduled, a call for interest Gauging
  # interest.
  defp publish!(mode \\ :fixed_date) do
    draft = draft!(mode)

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    draft.id.value
  end

  # A draft by the organizer in `mode`, private to them.
  defp draft!(mode) do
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
          mode: Atom.to_string(mode),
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
