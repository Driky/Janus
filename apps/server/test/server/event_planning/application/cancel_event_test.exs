defmodule Server.EventPlanning.Application.CancelEventTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.CancelEvent
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.LateEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"

  # The status change and its domain event commit together, so the bot
  # draws the post of an event that is off.
  test "cancels a scheduled event for its organizer, storing it cancelled and recording EventCancelled" do
    event = publish!()
    event_id = event.id.value

    expected_recorded = [
      {"EventCancelled", %{"event_id" => event_id, "person_id" => @organizer_id}}
    ]

    {:ok, cancelled} = cancel(event_id, @organizer_id)

    assert {cancelled.status, stored_status(event), recorded("EventCancelled")} ==
             {:cancelled, :cancelled, expected_recorded}
  end

  # A draft is off before anyone saw it: it has no forum channel, and so
  # no post to draw.
  test "cancels its organizer's draft, which keeps no forum post reference" do
    draft = draft!()

    {:ok, cancelled} = cancel(draft.id.value, @organizer_id)

    assert {cancelled.status, EctoEventRepository.fetch(draft.id)} ==
             {:cancelled, {:ok, %{draft | status: :cancelled}}}
  end

  # A draft is private to its organizers, and no role in its Discord server
  # makes anyone an organizer: telling it apart from a missing event would
  # reveal it, as for publishing.
  test "finds no event for a Person who does not organize the draft, and cancels nothing" do
    draft = draft!()
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = cancel(draft.id.value, other_person_id)

    assert {result, EctoEventRepository.fetch(draft.id)} == {{:error, :not_found}, {:ok, draft}}
  end

  # Every reader sees a published event, but only its organizers cancel
  # it, whatever their role in its Discord server.
  test "refuses to cancel a published event for a Person who does not organize it, recording nothing" do
    event = publish!()
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = cancel(event.id.value, other_person_id)

    assert {result, stored_status(event), recorded("EventCancelled")} ==
             {{:error, :not_an_organizer}, :scheduled, []}
  end

  # A retried click, or a second organizer's: the event is off already.
  test "answers a cancel of an event cancelled already with it, recording nothing more" do
    event = publish!()
    {:ok, first} = cancel(event.id.value, @organizer_id)
    expected_recorded_count = 1

    result = cancel(event.id.value, @organizer_id)

    assert {result, length(recorded("EventCancelled"))} == {{:ok, first}, expected_recorded_count}
  end

  # Two clicks on Yes, cancel it at once: the other one stores its cancel
  # between this cancel's read and its write, which the repository then
  # refuses, so this one reads the event again and is answered with it.
  test "answers a cancel that another cancel overtook with the event it cancelled, recording nothing more" do
    event = publish!()
    event_id = event.id.value
    expected_recorded_count = 1

    LateEventRepository.compete_before_cancel(fn -> cancel(event_id, @organizer_id) end)

    result =
      CancelEvent.run(LateEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: @organizer_id
      })

    assert {result, length(recorded("EventCancelled"))} ==
             {EctoEventRepository.fetch(event.id), expected_recorded_count}
  end

  # A cancel racing a publish of the same draft: the publish stores its
  # forum channel between this cancel's read and its write. The event
  # stored is a published event, cancelled, which every reader sees and
  # whose post the bot draws, so the answer must not show the draft as
  # read, with no forum post reference.
  test "answers a cancel that a publish overtook with the published event it cancelled" do
    draft = draft!()
    publish = %{event_id: draft.id.value, acting_person_id: @organizer_id}

    LateEventRepository.compete_before_cancel(fn ->
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, publish, @now)
    end)

    result = CancelEvent.run(LateEventRepository, EctoDatePollRepository, publish)

    assert result == EctoEventRepository.fetch(draft.id)
  end

  # The scheduler marked the event first: cancelling goes by its status,
  # and an event that took place is no longer off-able.
  test "refuses to cancel an event the scheduler marked as took place, recording nothing" do
    event = publish!()
    # The draft starts at 18:00 in Paris, 16:00 UTC, for 180 minutes.
    after_its_end = ~U[2027-06-12 19:00:01Z]
    batch_size = 100
    %{marked: 1} = MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)

    result = cancel(event.id.value, @organizer_id)

    assert {result, stored_status(event), recorded("EventCancelled")} ==
             {{:error, :already_took_place}, :took_place, []}
  end

  # The scheduler marks the event between this cancel's read of it,
  # scheduled, and its write, which the repository then refuses: the
  # event read again took place, so the cancel is refused as one made
  # after the marking would be, and the event never reads as off.
  test "refuses a cancel the scheduler's marking overtook, recording no EventCancelled" do
    event = publish!()
    # The draft starts at 18:00 in Paris, 16:00 UTC, for 180 minutes.
    after_its_end = ~U[2027-06-12 19:00:01Z]
    batch_size = 100

    LateEventRepository.compete_before_cancel(fn ->
      MarkEventsTookPlace.run(EctoEventRepository, after_its_end, batch_size)
    end)

    result =
      CancelEvent.run(LateEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id
      })

    assert {result, stored_status(event), recorded("EventCancelled")} ==
             {{:error, :already_took_place}, :took_place, []}
  end

  # The organizer confirmed cancelling a private draft, which was
  # published since: cancelling it now would be public.
  test "refuses a cancel given only while a draft once the event was published, recording nothing" do
    event = publish!()

    result =
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event.id.value,
        acting_person_id: @organizer_id,
        only_while_draft: true
      })

    assert {result, stored_status(event), recorded("EventCancelled")} ==
             {{:error, :no_longer_a_draft}, :scheduled, []}
  end

  # The publish stores its forum channel between this cancel's read of the
  # draft and its write: the store must refuse the cancel, so the
  # published event is never cancelled on a consent given for a draft.
  test "refuses a cancel given only while a draft that a publish overtook, recording no EventCancelled" do
    draft = draft!()
    publish = %{event_id: draft.id.value, acting_person_id: @organizer_id}

    LateEventRepository.compete_before_cancel(fn ->
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, publish, @now)
    end)

    result =
      CancelEvent.run(
        LateEventRepository,
        EctoDatePollRepository,
        Map.put(publish, :only_while_draft, true)
      )

    assert {result, stored_status(draft), recorded("EventCancelled")} ==
             {{:error, :no_longer_a_draft}, :scheduled, []}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event to cancel under an ID #{label}" do
      assert cancel(unquote(event_id), @organizer_id) == {:error, :not_found}
    end
  end

  defp cancel(event_id, acting_person_id),
    do:
      CancelEvent.run(EctoEventRepository, EctoDatePollRepository, %{
        event_id: event_id,
        acting_person_id: acting_person_id
      })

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
