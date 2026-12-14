defmodule Server.EventPlanning.Infrastructure.EctoDatePollRepositoryTest do
  use Server.DataCase, async: true

  import Server.EventVersionsFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias Server.EventPlanning.Domain.Title
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @drafter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @forum_channel_id ChannelId.new!("1578694137836732426")
  @now ~U[2026-12-06 12:00:00Z]
  @saturday ~U[2027-06-12 16:00:00Z]
  @sunday ~U[2027-06-13 16:00:00Z]
  @deadline ~U[2027-06-09 16:00:00Z]

  # The poll, the event's new status and the domain event commit together:
  # the bot draws the post of an event that picks a date, from the poll it
  # then reads.
  test "stores an opened poll with its event picking a date, its tentative date cleared, and records DatePollOpened with the next Event version" do
    gauging_interest = gauging_interest!()
    event_id = gauging_interest.id.value
    poll = poll(gauging_interest)
    {:ok, picking, recorded} = Event.open_date_poll(gauging_interest, poll, @drafter, nil)

    expected_recorded = [
      {"DatePollOpened",
       %{
         "event_id" => event_id,
         "date_poll_id" => poll.id.value,
         "person_id" => @drafter.value
       }}
    ]

    opened = EctoDatePollRepository.open(picking, poll, recorded)

    assert {opened, EctoDatePollRepository.current(gauging_interest.id),
            EctoEventRepository.fetch(gauging_interest.id), recorded("DatePollOpened"),
            versions(event_id)} ==
             {{:ok, poll}, {:ok, poll}, {:ok, picking}, expected_recorded, {3, [1, 2, 3]}}
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  # A poll of two evenings, typed latest first, on `event`.
  defp poll(event) do
    {:ok, poll} =
      DatePoll.open(
        %{
          id: EctoDatePollRepository.next_id(),
          event_id: event.id,
          options: [
            %DateOption{id: EctoDatePollRepository.next_option_id(), starts_at: @sunday},
            %DateOption{id: EctoDatePollRepository.next_option_id(), starts_at: @saturday}
          ],
          duration: EventDuration.new!(180),
          time_zone: TimeZone.new!("Europe/Paris"),
          deadline_at: @deadline,
          bump_every_day: true
        },
        @now
      )

    poll
  end

  # A call for interest with a tentative date, published: it gauges
  # interest, as stored.
  defp gauging_interest! do
    event_id = EctoEventRepository.next_id()

    schedule = %Schedule{
      starts_at: @saturday,
      time_zone: TimeZone.new!("Europe/Paris"),
      duration: EventDuration.new!(180)
    }

    {event, event_drafted} =
      Event.draft(
        event_id,
        DiscordServerId.new!("1100000000000000001"),
        @drafter,
        Title.new!("Picnic by the lake"),
        Description.new!("Bring something to share."),
        :call_for_interest,
        schedule,
        nil
      )

    :ok = EctoEventRepository.add_draft(event, request(event), [event_drafted])
    {:ok, published, event_published} = Event.publish(event, @forum_channel_id, @now)
    {:ok, stored} = EctoEventRepository.publish(published, [event_published])
    stored
  end

  defp request(%Event{id: %EventId{} = event_id} = event) do
    %DraftRequest{
      acting_person_id: @drafter,
      idempotency_key: IdempotencyKey.new!("discord-interaction:" <> event_id.value),
      event_id: event_id,
      discord_server_id: event.discord_server_id.value,
      title: event.title.value,
      description: event.description.value,
      mode: Atom.to_string(event.mode),
      starts_at: event.schedule.starts_at,
      time_zone: event.schedule.time_zone.name,
      duration_minutes: event.schedule.duration.minutes,
      drafted_again_from: nil
    }
  end
end
