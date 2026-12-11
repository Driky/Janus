defmodule Server.EventPlanning.Application.ArchiveEventTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.ArchiveEvent
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"
  # The draft starts at 18:00 in Paris, 16:00 UTC, for 180 minutes.
  @after_its_end ~U[2027-06-12 19:00:01Z]
  @batch_size 100

  # No expense is recorded yet, so an event that took place has none: it
  # is archived, Done, and the bot closes and locks its post.
  test "archives an event that took place, storing it done and recording EventArchived" do
    event = took_place!()
    event_id = event.id.value
    expected_recorded = [{"EventArchived", %{"event_id" => event_id}}]

    result = archive(event_id)

    assert {result, stored_status(event), recorded("EventArchived")} ==
             {{:ok, :archived}, :done, expected_recorded}
  end

  # The policy runs again after a crash, a replay or a reset checkpoint:
  # an event archived already is answered so, and nothing more is stored.
  test "answers the archiving of an event done already so, recording nothing more" do
    event = took_place!()
    {:ok, :archived} = archive(event.id.value)
    expected_recorded_count = 1

    result = archive(event.id.value)

    assert {result, length(recorded("EventArchived"))} ==
             {{:ok, :already_done}, expected_recorded_count}
  end

  # EventTookPlace says the event took place when it was recorded; only a
  # row written past the repository, or a later status, makes it anything
  # but Took place or Done when the policy reads it. A scheduled event
  # stands for one here.
  test "refuses to archive an event that did not take place, recording nothing" do
    event = publish!()

    result = archive(event.id.value)

    assert {result, stored_status(event), recorded("EventArchived")} ==
             {{:error, :not_took_place}, :scheduled, []}
  end

  # Two archivings at once (two servers side by side during a deploy, a
  # replay): the other stores its archiving between this one's read and its
  # write, which the repository then refuses, so this one reads the event
  # again and is answered as an archiving of an event done already.
  test "answers an archiving that another archiving overtook as done already, recording nothing more" do
    event = took_place!()
    event_id = event.id.value
    expected_recorded_count = 1

    LateEventRepository.compete_before_archive(fn -> archive(event_id) end)

    result = ArchiveEvent.run(LateEventRepository, %{event_id: event_id})

    assert {result, length(recorded("EventArchived"))} ==
             {{:ok, :already_done}, expected_recorded_count}
  end

  # The policy archives the event an EventTookPlace names, and only a row
  # written past the repository could name one by an ID that is no
  # EventId: the domain refuses it as it refuses an ID no event has, so
  # the policy logs it and moves past it rather than crash on it.
  test "finds no event to archive under an ID that is not an EventId" do
    not_an_event_id = "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

    assert archive(not_an_event_id) == {:error, :not_found}
  end

  defp archive(event_id), do: ArchiveEvent.run(EctoEventRepository, %{event_id: event_id})

  defp stored_status(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.status
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  defp took_place! do
    event = publish!()
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, @after_its_end, @batch_size)
    event
  end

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

  defp draft! do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: @discord_server_id,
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

    event
  end
end
