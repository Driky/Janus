defmodule Server.EventPlanning.Infrastructure.EventRescheduledContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventRescheduled
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @going_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's EventRescheduledData, the
  # event's and the organizer's IDs, the schedule set and the one it
  # replaced, each its start as a UTC instant, the zone it was stated in
  # and its duration, and the PersonIds of those who were Going.
  test "maps EventRescheduled to a payload the spec's EventRescheduledData takes" do
    time_zone = "Europe/Paris"
    previous_time_zone = "Europe/Lisbon"

    event_rescheduled = %EventRescheduled{
      event_id: EventId.new!(@event_id),
      person_id: PersonId.new!(@person_id),
      schedule: %Schedule{
        starts_at: ~U[2027-07-10 17:30:00Z],
        time_zone: TimeZone.new!(time_zone),
        duration: EventDuration.new!(240)
      },
      previous_schedule: %Schedule{
        starts_at: ~U[2027-07-03 18:30:00Z],
        time_zone: TimeZone.new!(previous_time_zone),
        duration: EventDuration.new!(120)
      },
      going_cleared_person_ids: [PersonId.new!(@going_person_id)]
    }

    expected_type = "EventRescheduled"

    expected_payload = %{
      "event_id" => @event_id,
      "person_id" => @person_id,
      "schedule" => %{
        "starts_at" => "2027-07-10T17:30:00Z",
        "time_zone" => time_zone,
        "duration_minutes" => 240
      },
      "previous_schedule" => %{
        "starts_at" => "2027-07-03T18:30:00Z",
        "time_zone" => previous_time_zone,
        "duration_minutes" => 120
      },
      "going_cleared_person_ids" => [@going_person_id]
    }

    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/EventRescheduledData"}

    payload = event_rescheduled |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(event_rescheduled), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok,
               %{
                 event_id: @event_id,
                 person_id: @person_id,
                 schedule: %{
                   starts_at: ~U[2027-07-10 17:30:00Z],
                   time_zone: time_zone,
                   duration_minutes: 240
                 },
                 previous_schedule: %{
                   starts_at: ~U[2027-07-03 18:30:00Z],
                   time_zone: previous_time_zone,
                   duration_minutes: 120
                 },
                 going_cleared_person_ids: [@going_person_id]
               }}}
  end
end
