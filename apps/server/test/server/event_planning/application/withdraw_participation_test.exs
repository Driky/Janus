defmodule Server.EventPlanning.Application.WithdrawParticipationTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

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

  defp withdraw(event_id, person_id) do
    WithdrawParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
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
