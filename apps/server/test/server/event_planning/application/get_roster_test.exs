defmodule Server.EventPlanning.Application.GetRosterTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DeclineParticipation
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetRoster
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.WithdrawParticipation
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @first_to_join_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"
  @second_to_join_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @withdrawn_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @declined_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5f"

  # The bot's domain event handlers act for no Person: they read the
  # roster of a published event, Interested and Going, in the order its
  # participants joined it, as the personal event view lists it.
  test "gives a reader acting for no Person the roster of a published event, in the order its participants joined it" do
    published = publish!()
    {:ok, first_to_join} = declare(published.id.value, @first_to_join_id)
    {:ok, _second_interested} = declare(published.id.value, @second_to_join_id)
    {:ok, second_to_join} = confirm(published.id.value, @second_to_join_id)

    result = GetRoster.run(EctoEventRepository, EctoParticipationRepository, published.id.value)

    assert result == {:ok, [first_to_join, second_to_join]}
  end

  # A Withdrawn participant comes back only on their own, as anyone joins:
  # off the roster, the confirm request the bot reads it for never asks
  # them, nor a Declined one.
  test "gives a roster without the participants who withdrew or declined" do
    published = publish!()
    {:ok, interested} = declare(published.id.value, @first_to_join_id)
    {:ok, _withdrawn_was_interested} = declare(published.id.value, @withdrawn_id)
    {:ok, _withdrawn} = withdraw(published.id.value, @withdrawn_id)
    {:ok, _declined} = decline(published.id.value, @declined_id)

    result = GetRoster.run(EctoEventRepository, EctoParticipationRepository, published.id.value)

    assert result == {:ok, [interested]}
  end

  defp withdraw(event_id, person_id) do
    WithdrawParticipation.run(EctoEventRepository, EctoParticipationRepository, %{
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

  defp confirm(event_id, person_id) do
    ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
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
    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft!().id.value, acting_person_id: @organizer_id},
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
