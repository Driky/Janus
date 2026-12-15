defmodule Server.EventPlanning.Application.WithdrawParticipationTest do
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

  # A participant on the roster who withdraws leaves it: the status change
  # and its domain events commit together, so the bot tells the organizers
  # and redraws the status card from a roster without them. The
  # participation is kept, Withdrawn: they stay a participant.
  for {label, answers} <- [
        {"an Interested participant", [DeclareInterest]},
        {"a Going participant", [DeclareInterest, ConfirmAttendance]}
      ] do
    test "stores #{label} Withdrawn and records ParticipantWithdrew, then RosterChanged" do
      event_id = publish!()
      answer!(unquote(answers), event_id, @person_id)

      expected_participation = %Participation{
        event_id: EventId.new!(event_id),
        person_id: PersonId.new!(@person_id),
        status: :withdrawn
      }

      expected_recorded = [
        {"ParticipantWithdrew", %{"event_id" => event_id, "person_id" => @person_id}},
        {"RosterChanged", %{"event_id" => event_id}}
      ]

      already_recorded = length(recorded())

      result = withdraw(event_id, @person_id)

      assert {result,
              EctoParticipationRepository.fetch(
                EventId.new!(event_id),
                PersonId.new!(@person_id)
              ), Enum.drop(recorded(), already_recorded)} ==
               {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
    end
  end

  # A repeat click is answered as the first one was, and the bot tells the
  # organizers once.
  test "answers a participant who withdraws again with their participation, recording nothing more" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    {:ok, first} = withdraw(event_id, @person_id)
    expected_withdrew_count = 1

    result = withdraw(event_id, @person_id)

    assert {result, length(withdrew())} == {{:ok, first}, expected_withdrew_count}
  end

  # A draft is private to its organizers, as for declining: anyone else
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

      result = withdraw(event_id, @person_id)

      assert {result, recorded()} == {{:error, :not_found}, expected_recorded}
    end
  end

  # The refusals, in the order they are checked: the event's own (a draft
  # its organizer sees, which only the API lets them ask about, and an
  # event cancelled after the Person joined it), then a Person not on its
  # roster, with no participation or Declined, who has nothing to withdraw
  # from.
  for {label, arrangement, expected_reason} <- [
        {"a draft its organizer sees", :own_draft, :not_published},
        {"an event cancelled after the Person declared interest", :cancelled, :no_longer_open},
        {"an event the Person has no participation in", :no_participation, :not_on_roster},
        {"an event the Person declined", :declined, :not_on_roster}
      ] do
    test "refuses a withdrawal from #{label} as #{expected_reason}, recording no ParticipantWithdrew" do
      {event_id, person_id} = arrange(unquote(arrangement))
      expected_reason = unquote(expected_reason)

      result = withdraw(event_id, person_id)

      assert {result, withdrew()} == {{:error, expected_reason}, []}
    end
  end

  # The event is read, open, before the participation repository's
  # transaction opens; a cancel committed in between is caught by the
  # write, which checks the status again under a lock on the event's row.
  test "refuses a withdrawal from an event cancelled between its read and the write as no longer open, recording no ParticipantWithdrew" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    expected_withdrew = []

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _cancelled} =
        CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id
        })
    end)

    result = withdraw_late(event_id, @person_id)

    assert {result, withdrew()} == {{:error, :no_longer_open}, expected_withdrew}
  end

  # The scheduler marking the event took place, committed between the
  # withdrawal's read of the event and its write, is caught the same way.
  test "refuses a withdrawal from an event marked took place between its read and the write as no longer open, recording no ParticipantWithdrew" do
    event_id = publish!()
    answer!([DeclareInterest, ConfirmAttendance], event_id, @person_id)
    after_its_end = ~U[2027-06-12 22:00:00Z]
    batch_size = 10
    expected_withdrew = []

    LateParticipationRepository.compete_before_update(fn ->
      %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
    end)

    result = withdraw_late(event_id, @person_id)

    assert {result, withdrew()} == {{:error, :no_longer_open}, expected_withdrew}
  end

  # Two withdrawals of one participant race, the bot and the web app or a
  # double click: the other stores Withdrawn between this one's read of the
  # participation, Interested, and its write, which then changes nothing.
  # Decided again from the participation stored, this one is answered
  # Withdrawn, and the bot tells the organizers once.
  test "answers a withdrawal that lost the race to another with the participant Withdrawn, recording nothing more" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :withdrawn
    }

    expected_withdrew_count = 1

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _withdrawn} = withdraw(event_id, @person_id)
    end)

    result = withdraw_late(event_id, @person_id)

    assert {result, length(withdrew())} ==
             {{:ok, expected_participation}, expected_withdrew_count}
  end

  # A participant clicks Going and Withdraw at once: the confirmation
  # stores them Going between this withdrawal's read, Interested, and its
  # write, which then changes nothing. Decided again from the participation
  # stored, the withdrawal takes them off the roster from Going.
  test "withdraws a participant whose withdrawal lost the race to their confirmation of Going, recording ParticipantWithdrew, then RosterChanged" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :withdrawn
    }

    expected_recorded = [
      {"InterestDeclared", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}},
      {"AttendanceConfirmed", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}},
      {"ParticipantWithdrew", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    LateParticipationRepository.compete_before_update(fn ->
      answer!([ConfirmAttendance], event_id, @person_id)
    end)

    result = withdraw_late(event_id, @person_id)

    assert {result, recorded()} == {{:ok, expected_participation}, expected_recorded}
  end

  # A participant clicks Can't make it on the status card and Withdraw on
  # the Overview tab at once: the decline stores them Declined between
  # this withdrawal's read, Interested, and its write, which then changes
  # nothing. Decided again from the participation stored, the withdrawal
  # finds them off the roster, refused, and the decline stands.
  test "refuses a withdrawal that lost the race to the participant's decline as not on the roster, recording no ParticipantWithdrew" do
    event_id = publish!()
    answer!([DeclareInterest], event_id, @person_id)
    expected_withdrew = []

    LateParticipationRepository.compete_before_update(fn ->
      answer!([DeclineParticipation], event_id, @person_id)
    end)

    result = withdraw_late(event_id, @person_id)

    assert {result, withdrew()} == {{:error, :not_on_roster}, expected_withdrew}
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

  defp arrange(:no_participation), do: {publish!(), @person_id}

  defp arrange(:declined) do
    event_id = publish!()
    answer!([DeclareInterest, DeclineParticipation], event_id, @person_id)
    {event_id, @person_id}
  end

  defp event_id(:draft), do: draft!(:fixed_date).id.value
  defp event_id(:no_event), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:other_version), do: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

  defp withdraw(event_id, person_id) do
    WithdrawParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  # A withdrawal whose write is preceded by the competing write given to
  # LateParticipationRepository.
  defp withdraw_late(event_id, person_id) do
    WithdrawParticipation.run(EctoEventRepository, LateParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  # The Person's RSVP answers before the withdrawal, each through its use
  # case.
  defp answer!(use_cases, event_id, person_id) do
    for use_case <- use_cases do
      {:ok, _participation} =
        use_case.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end
  end

  # The domain events an RSVP answer or a withdrawal records, in the
  # outbox, oldest first; drafting and publishing record others.
  defp recorded do
    Repo.all(
      from row in OutboxRow,
        where:
          row.type in [
            "InterestDeclared",
            "AttendanceConfirmed",
            "ParticipationDeclined",
            "ParticipantWithdrew",
            "RosterChanged"
          ],
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
  end

  # The ParticipantWithdrew rows of the outbox.
  defp withdrew do
    Repo.all(from row in OutboxRow, where: row.type == "ParticipantWithdrew", select: row.payload)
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
