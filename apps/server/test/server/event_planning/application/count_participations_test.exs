defmodule Server.EventPlanning.Application.CountParticipationsTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.CountParticipations
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The status card shows the count; the participants of another event
  # are not this one's.
  test "counts the participants Interested in the event, and no other event's" do
    event_id = publish!()
    other_event_id = publish!()
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a51")
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    declare!(other_event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a53")
    expected_counts = %{interested: 2, going: 0, declined: 0}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  # The status card shows the headcount, while plus-ones do not exist: the
  # participants Going, apart from those only Interested.
  test "counts the participants Going in the event apart from those Interested" do
    event_id = publish!()
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a51")
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    confirm!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    expected_counts = %{interested: 1, going: 1, declined: 0}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  # The status card shows how many said they are not coming: those who
  # declined, whether or not they were on the roster before, counted apart
  # from the roster.
  test "counts the participants Declined in the event apart from those Interested and Going" do
    event_id = publish!()
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a51")
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    decline!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    decline!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a53")
    expected_counts = %{interested: 1, going: 0, declined: 2}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  # The status card's counts are Going, Interested and Declined: a
  # participant who withdrew left the roster without answering Can't make
  # it, and is counted in none of them.
  test "counts a Withdrawn participant in none of Interested, Going and Declined" do
    event_id = publish!()
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a51")
    declare!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    confirm!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    withdraw!(event_id, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a52")
    expected_counts = %{interested: 1, going: 0, declined: 0}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  # A draft takes no interest, and a published event starts with nobody.
  test "counts nobody Interested, Going or Declined in an event nobody declared interest in" do
    event_id = publish!()
    expected_counts = %{interested: 0, going: 0, declined: 0}

    counts = CountParticipations.run(EctoParticipationRepository, event_id)

    assert counts == expected_counts
  end

  defp withdraw!(event_id, person_id) do
    {:ok, _participation} =
      WithdrawParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  defp confirm!(event_id, person_id) do
    {:ok, _participation} =
      ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  defp decline!(event_id, person_id) do
    {:ok, _participation} =
      DeclineParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  defp declare!(event_id, person_id) do
    {:ok, _participation} =
      DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
        event_id: event_id,
        acting_person_id: person_id
      })
  end

  # A draft by the organizer, published: Scheduled.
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
          description: "",
          mode: "fixed_date",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    {:ok, _published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    draft.id.value
  end
end
