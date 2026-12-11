defmodule Server.EventPlanning.Application.SetDateTest do
  use Server.DataCase, async: true

  import Ecto.Query
  import Server.SnowflakeFixture

  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.SetDate
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"
  # 19:30 in Lisbon on July 3, 2027, is 18:30 UTC (summer time).
  @stated_schedule %{
    starts_at_local: "2027-07-03T19:30",
    time_zone: "Europe/Lisbon",
    duration_minutes: 240
  }
  @starts_at ~U[2027-07-03 18:30:00Z]

  # The date and its domain event commit together, so the bot draws the
  # post of an event that is scheduled, and asks those interested to
  # confirm.
  test "sets the date of a call for interest for its organizer, scheduling it and recording EventScheduled" do
    event = publish_call_for_interest!()
    event_id = event.id.value

    expected_recorded = [
      {"EventScheduled",
       %{
         "event_id" => event_id,
         "person_id" => @organizer_id,
         "schedule" => %{
           "starts_at" => "2027-07-03T18:30:00Z",
           "time_zone" => "Europe/Lisbon",
           "duration_minutes" => 240
         }
       }}
    ]

    {:ok, scheduled} = set_date(event_id, @organizer_id, @stated_schedule)

    assert {scheduled.status, scheduled.schedule.starts_at, stored(event),
            recorded("EventScheduled")} ==
             {:scheduled, @starts_at, {:scheduled, @starts_at, true}, expected_recorded}
  end

  # A draft is private to its organizers: telling it apart from a missing
  # event would reveal it, as for setting the place.
  test "finds no event for a Person who does not organize the draft, and sets no date" do
    draft = draft!("call_for_interest")
    other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    result = set_date(draft.id.value, other_person_id, @stated_schedule)

    assert {result, recorded("EventScheduled")} == {{:error, :not_found}, []}
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event to set the date of under an ID #{label}" do
      assert set_date(unquote(event_id), @organizer_id, @stated_schedule) == {:error, :not_found}
    end
  end

  defp set_date(event_id, acting_person_id, schedule),
    do:
      SetDate.run(
        EctoEventRepository,
        %{event_id: event_id, acting_person_id: acting_person_id, schedule: schedule},
        @now
      )

  defp stored(event) do
    {:ok, stored} = EctoEventRepository.fetch(event.id)
    {stored.status, stored.schedule && stored.schedule.starts_at, stored.date_set}
  end

  defp recorded(type),
    do:
      Repo.all(
        from row in OutboxRow,
          where: row.type == ^type,
          order_by: [row.transaction_id, row.sequence],
          select: {row.type, row.payload}
      )

  defp publish_call_for_interest! do
    draft = draft!("call_for_interest")

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
        @now
      )

    published
  end

  # A draft in `mode`, with a tentative date for a call for interest:
  # 18:00 in Paris on June 12, 2027, for 180 minutes.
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
