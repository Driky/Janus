defmodule Server.EventVersionGuardTest do
  # Each test breaks the Event version on purpose, which the guard every
  # DataCase test ends with would report: it opts out, and checks itself.
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.DomainEvents
  alias Server.DomainEvents.VersionedDomainEvent
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.RosterChanged
  alias Server.EventPlanning.Domain.Title
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventVersionGuard

  @moduletag :writes_past_the_event_version

  @drafter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")

  # A later command that records a domain event about an Event and hands
  # it a version without advancing the Event's row: the outbox takes it,
  # and only the guard sees the Event left behind.
  test "reports an Event whose row was not advanced with the domain event recorded about it" do
    event = drafted!()
    recorded_version = 2
    expected = ~r/#{event.id.value}: version 1 on its row, 2 the highest of its outbox rows/

    {:ok, :recorded, _published} =
      DomainEvents.transact(fn ->
        {:ok, :recorded,
         [VersionedDomainEvent.new(%RosterChanged{event_id: event.id}, recorded_version)]}
      end)

    assert_raise ExUnit.AssertionError, expected, &EventVersionGuard.check!/0
  end

  # A command that advanced the row by more than the domain events it
  # recorded: the Event's version no longer counts them.
  test "reports an Event whose row was advanced past the domain events recorded about it" do
    event = drafted!()
    expected = ~r/#{event.id.value}: version 3 on its row, 1 the highest of its outbox rows/

    Repo.query!("UPDATE event_planning.events SET version = version + 2 WHERE id = $1", [
      Ecto.UUID.dump!(event.id.value)
    ])

    assert_raise ExUnit.AssertionError, expected, &EventVersionGuard.check!/0
  end

  # A command that advanced the row by more than it records, and paired
  # its domain events so the last one takes the new version (a domain
  # event counted, then filtered out): the highest version matches the
  # row, but a version is missing for good, which a consumer would take
  # for a gap.
  test "reports an Event whose outbox rows' versions leave a gap below the highest" do
    event = drafted!()
    recorded_version = 3

    expected =
      ~r/#{event.id.value}: version 3 on its row, 3 the highest of its outbox rows \(2 rows/

    {:ok, :recorded, _published} =
      DomainEvents.transact(fn ->
        Repo.query!("UPDATE event_planning.events SET version = version + 2 WHERE id = $1", [
          Ecto.UUID.dump!(event.id.value)
        ])

        {:ok, :recorded,
         [VersionedDomainEvent.new(%RosterChanged{event_id: event.id}, recorded_version)]}
      end)

    assert_raise ExUnit.AssertionError, expected, &EventVersionGuard.check!/0
  end

  defp drafted! do
    {event, event_drafted} =
      Event.draft(
        EventId.new!(Uniq.UUID.uuid7()),
        DiscordServerId.new!("1100000000000000001"),
        @drafter,
        Title.new!("Picnic by the lake"),
        Description.new!(""),
        :call_for_interest,
        nil,
        nil
      )

    request = %DraftRequest{
      acting_person_id: @drafter,
      idempotency_key: IdempotencyKey.new!("discord-interaction:" <> unique_snowflake()),
      event_id: event.id,
      discord_server_id: event.discord_server_id.value,
      title: event.title.value,
      description: event.description.value,
      mode: "call_for_interest",
      starts_at: nil,
      time_zone: nil,
      duration_minutes: nil,
      drafted_again_from: nil
    }

    :ok = EctoEventRepository.add_draft(event, request, [event_drafted])
    event
  end
end
