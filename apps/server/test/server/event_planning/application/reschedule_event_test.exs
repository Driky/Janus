defmodule Server.EventPlanning.Application.RescheduleEventTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.ConfirmAttendance
  alias Server.EventPlanning.Application.DeclareInterest
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RescheduleEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @going_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a6a"
  @interested_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a6b"
  @discord_server_id "1100000000000000001"
  # 19:30 in Lisbon on July 3, 2027, is 18:30 UTC (summer time).
  @stated_schedule %{
    starts_at_local: "2027-07-03T19:30",
    time_zone: "Europe/Lisbon",
    duration_minutes: 240
  }
  @starts_at ~U[2027-07-03 18:30:00Z]
  # The date the event is drafted with: 18:00 in Paris on June 12, 2027,
  # 16:00 UTC, for 180 minutes.
  @drafted_schedule %{
    "starts_at" => "2027-06-12T16:00:00Z",
    "time_zone" => "Europe/Paris",
    "duration_minutes" => 180
  }

  # The new date, those it turns back to Interested and its domain events
  # commit together, so the bot draws the post with the new date and asks
  # everyone Interested, those who had confirmed included, to confirm
  # again.
  test "reschedules a scheduled event for its organizer, turning those Going Interested and recording EventRescheduled, then RosterChanged" do
    event = scheduled!()
    event_id = event.id.value
    interested!(event_id, [@going_id, @interested_id])
    going!(event_id, [@going_id])

    expected_recorded = [
      {"EventRescheduled",
       %{
         "event_id" => event_id,
         "person_id" => @organizer_id,
         "schedule" => %{
           "starts_at" => "2027-07-03T18:30:00Z",
           "time_zone" => "Europe/Lisbon",
           "duration_minutes" => 240
         },
         "previous_schedule" => @drafted_schedule,
         "going_cleared_person_ids" => [@going_id]
       }},
      {"RosterChanged", %{"event_id" => event_id}}
    ]

    {:ok, rescheduled} = reschedule(event_id, @organizer_id, @stated_schedule)

    assert {rescheduled.schedule.starts_at, starts_at(event), roster(event),
            last_recorded(event_id, 2)} ==
             {@starts_at, @starts_at, [{@going_id, :interested}, {@interested_id, :interested}],
              expected_recorded}
  end

  # A draft is private to its organizers: telling it apart from a missing
  # event would reveal it, as for setting the date.
  test "finds no event for a Person who does not organize the draft, and reschedules nothing" do
    draft = draft!("fixed_date")
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = reschedule(draft.id.value, other_person_id, @stated_schedule)

    assert {result, recorded("EventRescheduled")} == {{:error, :not_found}, []}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event to reschedule under an ID #{label}" do
      assert reschedule(unquote(event_id), @organizer_id, @stated_schedule) ==
               {:error, :not_found}
    end
  end

  defp reschedule(event_id, acting_person_id, schedule),
    do:
      RescheduleEvent.run(
        EctoEventRepository,
        EctoParticipationRepository,
        %{event_id: event_id, acting_person_id: acting_person_id, schedule: schedule},
        @now
      )

  defp starts_at(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    stored.schedule.starts_at
  end

  defp roster(event) do
    for participation <- EctoParticipationRepository.roster(event.id),
        do: {participation.person_id.value, participation.status}
  end

  defp recorded(type),
    do: Repo.all(from row in OutboxRow, where: row.type == ^type, select: row.payload)

  # The domain events about the event, in the order they were recorded,
  # from the last `count`.
  defp last_recorded(event_id, count) do
    Repo.all(
      from row in OutboxRow,
        where: fragment("?->>'event_id' = ?", row.payload, ^event_id),
        order_by: [row.transaction_id, row.sequence],
        select: {row.type, row.payload}
    )
    |> Enum.take(-count)
  end

  defp interested!(event_id, person_ids) do
    for person_id <- person_ids do
      {:ok, _interested} =
        DeclareInterest.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end
  end

  defp going!(event_id, person_ids) do
    for person_id <- person_ids do
      {:ok, _going} =
        ConfirmAttendance.run(EctoEventRepository, EctoParticipationRepository, %{
          event_id: event_id,
          acting_person_id: person_id
        })
    end
  end

  # A fixed date, published: scheduled.
  defp scheduled! do
    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft!("fixed_date").id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  # A draft in `mode`, with its date: 18:00 in Paris on June 12, 2027, for
  # 180 minutes.
  defp draft!(mode) do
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
          mode: mode,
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
