defmodule Server.EventPlanning.Application.DeclareInterestTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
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

  # The participation and its domain events commit together, so the bot
  # redraws the status card from a roster that holds the Person, and a
  # consumer of the outbox reads the fact before the roster change it
  # caused.
  test "stores the Person Interested in a published event and records InterestDeclared, then RosterChanged" do
    event_id = publish!()

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :interested
    }

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    result = declare(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded()} ==
             {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
  end

  # A repeat click is answered as the first one was, and the bot hears of
  # the Person's interest, and of the roster change, once.
  test "answers a Person who declares interest again with their participation, recording nothing more" do
    event_id = publish!()
    {:ok, first} = declare(event_id, @person_id)
    expected_recorded_count = 2

    result = declare(event_id, @person_id)

    assert {result, length(recorded())} ==
             {{:ok, first}, expected_recorded_count}
  end

  # Interested is an RSVP answer: a Going participant who clicks it goes
  # back to Interested, a change of their status on the roster.
  test "stores a Going participant Interested again and records InterestDeclared, then RosterChanged" do
    event_id = publish!()
    {:ok, interested} = declare(event_id, @person_id)

    {:ok, _going} =
      ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: @person_id
      })

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    result = declare(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded() |> Enum.take(-2)} ==
             {{:ok, interested}, {:ok, interested}, expected_recorded}
  end

  # A participant who declined comes back the way anyone joins: Interested
  # puts them back on the roster, from Declined, the status they were read
  # in.
  test "stores a Declined participant Interested again and records InterestDeclared, then RosterChanged" do
    event_id = publish!()

    {:ok, _declined} =
      DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: @person_id
      })

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :interested
    }

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    result = declare(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded()} ==
             {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
  end

  # A draft is private to its organizers, as for publishing: anyone else
  # gets what a missing event gets, since telling them apart would reveal
  # it. The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, arrangement} <- [
        {"a draft the Person does not organize", :draft},
        {"an ID no event has", :no_event},
        {"a UUID of another version, which no event has", :other_version}
      ] do
    test "finds no event for #{label}, recording nothing" do
      event_id = event_id(unquote(arrangement))
      expected_recorded = []

      result = declare(event_id, @person_id)

      assert {result, recorded()} == {{:error, :not_found}, expected_recorded}
    end
  end

  # Only the API lets an organizer ask: a draft has no post to click on.
  test "refuses interest in a draft its organizer sees as not published, recording nothing" do
    draft = draft!()
    expected_recorded = []

    result = declare(draft.id.value, @organizer_id)

    assert {result, recorded()} == {{:error, :not_published}, expected_recorded}
  end

  # The event is read, open, before the participation repository's
  # transaction opens; a cancel committed in between is caught by the
  # write that takes a Going participant back to Interested, which checks
  # the status again under a lock on the event's row.
  test "refuses a Going participant Interested again in an event cancelled between its read and the write as no longer open, recording nothing" do
    event_id = publish!()
    {:ok, _interested} = declare(event_id, @person_id)
    confirm!(event_id, @person_id)
    expected_recorded = recorded()

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _cancelled} =
        CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id
        })
    end)

    result = declare_late(event_id, @person_id)

    assert {result, recorded()} == {{:error, :no_longer_open}, expected_recorded}
  end

  # Two declarations of one Going participant race: the other takes them
  # back to Interested between this one's read of the participation,
  # Going, and its write, which then changes nothing. Decided again from
  # the participation stored, this one is answered Interested, and the bot
  # hears of the change once.
  test "answers a Going participant's declaration that lost the race to another with them Interested, recording nothing more" do
    event_id = publish!()
    {:ok, interested} = declare(event_id, @person_id)
    confirm!(event_id, @person_id)
    expected_interest_declared_count = 2

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _interested} = declare(event_id, @person_id)
    end)

    result = declare_late(event_id, @person_id)

    interest_declared =
      Enum.filter(recorded(), fn {type, _payload} -> type == "InterestDeclared" end)

    assert {result, length(interest_declared)} ==
             {{:ok, interested}, expected_interest_declared_count}
  end

  # A Person with no participation clicks Can't make it and Interested at
  # once: the decline stores them Declined between this declaration's
  # read, none, and its insert, which then stores nothing. Decided again
  # from the participation stored, the declaration puts them on the
  # roster, so the bot hears of both answers, the declaration with its
  # RosterChanged.
  test "stores Interested a Person whose first declaration lost the race to their first decline, recording InterestDeclared, then RosterChanged" do
    event_id = publish!()

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :interested
    }

    expected_recorded = [
      {"ParticipationDeclined", %{"event_id" => event_id, "person_id" => @person_id}},
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    LateParticipationRepository.compete_before_add(fn ->
      {:ok, _declined} =
        DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: @person_id
        })
    end)

    result = declare_late(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded_with_declines()} ==
             {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
  end

  defp event_id(:draft), do: draft!().id.value
  defp event_id(:no_event), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:other_version), do: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

  defp declare(event_id, person_id) do
    DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  # A declaration whose write is preceded by the competing write given to
  # LateParticipationRepository.
  defp declare_late(event_id, person_id) do
    DeclareInterest.run(EctoEventRepository, LateParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp confirm!(event_id, person_id) do
    {:ok, _going} =
      ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  # The domain events a declaration of interest records, in the outbox,
  # oldest first; drafting and publishing record others.
  defp recorded do
    Repo.all(
      from row in OutboxRow,
        where: row.type in ["InterestDeclared", "RosterChanged"],
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
  end

  # The domain events of every RSVP answer, a decline's included, in the
  # outbox, oldest first.
  defp recorded_with_declines do
    Repo.all(
      from row in OutboxRow,
        where: row.type in ["InterestDeclared", "ParticipationDeclined", "RosterChanged"],
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
  end

  # A draft by the organizer, published in its Discord server's forum
  # channel: Scheduled.
  defp publish! do
    draft = draft!()

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    draft.id.value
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
