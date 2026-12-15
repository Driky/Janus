defmodule Server.EventPlanning.Application.ConfirmAttendanceTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RescheduleEvent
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

  # The status change and its domain events commit together, so the bot
  # redraws the status card from a roster that holds the participant
  # Going, and a consumer of the outbox reads the fact before the roster
  # change it caused.
  test "stores an Interested participant Going and records AttendanceConfirmed, then RosterChanged" do
    event_id = publish!()
    declare!(event_id, @person_id)

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :going
    }

    expected_recorded = [
      {"AttendanceConfirmed", %{"event_id" => event_id, "person_id" => @person_id}},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    result = confirm(event_id, @person_id)

    assert {result,
            EctoParticipationRepository.fetch(EventId.new!(event_id), PersonId.new!(@person_id)),
            recorded_since_declaration()} ==
             {{:ok, expected_participation}, {:ok, expected_participation}, expected_recorded}
  end

  # A repeat click is answered as the first one was, and the bot hears of
  # the participant Going, and of the roster change, once.
  test "answers a participant who confirms Going again with their participation, recording nothing more" do
    event_id = publish!()
    declare!(event_id, @person_id)
    {:ok, first} = confirm(event_id, @person_id)
    expected_recorded_count = 4

    result = confirm(event_id, @person_id)

    assert {result, length(recorded())} == {{:ok, first}, expected_recorded_count}
  end

  # Anyone joins as Interested first: Going is for a participant on the
  # roster.
  test "refuses Going to a Person who never declared interest as not on the roster, recording nothing" do
    event_id = publish!()
    expected_recorded = []

    result = confirm(event_id, @person_id)

    assert {result, recorded()} == {{:error, :not_on_roster}, expected_recorded}
  end

  # A participant who declined is off the roster: they come back
  # Interested first, then Going.
  test "refuses Going to a Declined participant as not on the roster, recording no AttendanceConfirmed" do
    event_id = publish!()
    declare!(event_id, @person_id)

    {:ok, _declined} =
      DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: @person_id
      })

    expected_confirmed = []

    result = confirm(event_id, @person_id)

    assert {result, confirmed()} == {{:error, :not_on_roster}, expected_confirmed}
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

      result = confirm(event_id, @person_id)

      assert {result, recorded()} == {{:error, :not_found}, expected_recorded}
    end
  end

  # The event's own refusals, in the order the domain checks them, before
  # the participation: a draft its organizer sees (only the API lets them
  # ask, a draft has no post), an event cancelled after the Person joined
  # it, and a call for interest, whose date is not fixed yet.
  for {label, arrangement, expected_reason} <- [
        {"a draft its organizer sees", :own_draft, :not_published},
        {"an event cancelled after the Person declared interest", :cancelled, :no_longer_open},
        {"an event gauging interest", :gauging_interest, :not_scheduled}
      ] do
    test "refuses Going in #{label} as #{expected_reason}, recording no AttendanceConfirmed" do
      {event_id, person_id} = arrange(unquote(arrangement))
      expected_reason = unquote(expected_reason)

      result = confirm(event_id, person_id)

      assert {result, confirmed()} == {{:error, expected_reason}, []}
    end
  end

  # A Going button drawn for the date publishing fixed, clicked once the
  # event was rescheduled: the member never saw the new date, so nothing
  # is recorded for it.
  test "refuses Going from a button drawn for a date the event no longer has as date changed, recording no AttendanceConfirmed" do
    event_id = publish!()
    declare!(event_id, @person_id)
    published_version = 2
    reschedule!(event_id)

    result = confirm(event_id, @person_id, published_version)

    assert {result, confirmed()} == {{:error, :date_changed}, []}
  end

  # A reschedule commits between this confirmation's read of the event,
  # at the date the button was drawn for, and its write: the write checks
  # the date again under the event row's lock, so Going never lands on the
  # new date.
  test "refuses Going from a button drawn for the date read once a reschedule committed before the write, recording no AttendanceConfirmed" do
    event_id = publish!()
    declare!(event_id, @person_id)
    published_version = 2

    LateParticipationRepository.compete_before_update(fn -> reschedule!(event_id) end)

    result = confirm_late(event_id, @person_id, published_version)

    assert {result, confirmed()} == {{:error, :date_changed}, []}
  end

  # The event is read, open, before the participation repository's
  # transaction opens; a cancel committed in between is caught by the
  # write, which checks the status again under a lock on the event's row.
  test "refuses Going in an event cancelled between its read and the write as no longer open, recording no AttendanceConfirmed" do
    event_id = publish!()
    declare!(event_id, @person_id)
    expected_confirmed = []

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _cancelled} =
        CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
          event_id: event_id,
          acting_person_id: @organizer_id
        })
    end)

    result = confirm_late(event_id, @person_id)

    assert {result, confirmed()} == {{:error, :no_longer_open}, expected_confirmed}
  end

  # Two confirmations of one participant race: the other stores Going
  # between this one's read of the participation, Interested, and its
  # write, which then changes nothing. Decided again from the participation
  # stored, this one is answered Going, and the bot hears of it once.
  test "answers a confirmation that lost the race to another with the participant Going, recording nothing more" do
    event_id = publish!()
    declare!(event_id, @person_id)

    expected_participation = %Participation{
      event_id: EventId.new!(event_id),
      person_id: PersonId.new!(@person_id),
      status: :going
    }

    expected_confirmed_count = 1

    LateParticipationRepository.compete_before_update(fn ->
      {:ok, _going} = confirm(event_id, @person_id)
    end)

    result = confirm_late(event_id, @person_id)

    assert {result, length(confirmed())} ==
             {{:ok, expected_participation}, expected_confirmed_count}
  end

  defp arrange(:own_draft), do: {draft!(:fixed_date).id.value, @organizer_id}

  defp arrange(:cancelled) do
    event_id = publish!()
    declare!(event_id, @person_id)

    {:ok, _cancelled} =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: @organizer_id
      })

    {event_id, @person_id}
  end

  defp arrange(:gauging_interest) do
    event_id = publish!(:call_for_interest)
    declare!(event_id, @person_id)
    {event_id, @person_id}
  end

  defp event_id(:draft), do: draft!(:fixed_date).id.value
  defp event_id(:no_event), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:other_version), do: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

  defp confirm(event_id, person_id) do
    ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp confirm(event_id, person_id, expected_schedule_event_version) do
    ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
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

  # A confirmation whose write is preceded by the competing write given to
  # LateParticipationRepository.
  defp confirm_late(event_id, person_id) do
    ConfirmAttendance.run(EctoEventRepository, LateParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id
    })
  end

  defp confirm_late(event_id, person_id, expected_schedule_event_version) do
    ConfirmAttendance.run(EctoEventRepository, LateParticipationRepository, %{
      event_id: event_id,
      acting_person_id: person_id,
      expected_schedule_event_version: expected_schedule_event_version
    })
  end

  defp declare!(event_id, person_id) do
    {:ok, _participation} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  # The domain events a confirmation of attendance or a declaration of
  # interest records, in the outbox, oldest first; drafting and publishing
  # record others.
  defp recorded do
    Repo.all(
      from row in OutboxRow,
        where: row.type in ["InterestDeclared", "AttendanceConfirmed", "RosterChanged"],
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
  end

  # The AttendanceConfirmed rows of the outbox.
  defp confirmed do
    Repo.all(from row in OutboxRow, where: row.type == "AttendanceConfirmed", select: row.payload)
  end

  # The domain events recorded after the declaration of interest, in the
  # outbox, oldest first: the declaration records InterestDeclared and
  # RosterChanged, and drafting and publishing record others.
  defp recorded_since_declaration do
    recorded()
    |> Enum.drop_while(fn {type, _payload} -> type != "InterestDeclared" end)
    |> Enum.drop(2)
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
