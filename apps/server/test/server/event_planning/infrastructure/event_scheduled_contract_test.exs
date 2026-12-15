defmodule Server.EventPlanning.Infrastructure.EventScheduledContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventScheduled
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's EventScheduledData, the
  # event's and the organizer's IDs and the schedule set, its start as a
  # UTC instant, the zone it was stated in and its duration.
  test "maps EventScheduled to a payload the spec's EventScheduledData takes" do
    starts_at = "2027-07-03T17:30:00Z"
    time_zone = "Europe/Paris"
    duration_minutes = 240

    event_scheduled = %EventScheduled{
      event_id: EventId.new!(@event_id),
      person_id: PersonId.new!(@person_id),
      schedule: %Schedule{
        starts_at: ~U[2027-07-03 17:30:00Z],
        time_zone: TimeZone.new!(time_zone),
        duration: EventDuration.new!(duration_minutes)
      }
    }

    expected_type = "EventScheduled"

    expected_payload = %{
      "event_id" => @event_id,
      "person_id" => @person_id,
      "schedule" => %{
        "starts_at" => starts_at,
        "time_zone" => time_zone,
        "duration_minutes" => duration_minutes
      }
    }

    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/EventScheduledData"}

    payload = event_scheduled |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(event_scheduled), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok,
               %{
                 event_id: @event_id,
                 person_id: @person_id,
                 schedule: %{
                   starts_at: ~U[2027-07-03 17:30:00Z],
                   time_zone: time_zone,
                   duration_minutes: duration_minutes
                 }
               }}}
  end

  # The clear leader of a date poll is auto-accepted at its deadline:
  # nobody acted.
  test "maps an EventScheduled that names no Person to a null person_id, which the spec's EventScheduledData takes" do
    event_scheduled = %EventScheduled{
      event_id: EventId.new!(@event_id),
      person_id: nil,
      schedule: %Schedule{
        starts_at: ~U[2027-07-03 17:30:00Z],
        time_zone: TimeZone.new!("Europe/Paris"),
        duration: EventDuration.new!(240)
      }
    }

    data_schema = %Reference{"$ref": "#/components/schemas/EventScheduledData"}

    payload = event_scheduled |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert %{"person_id" => nil} = payload

    assert {:ok, %{person_id: nil}} =
             OpenApiSpex.cast_value(payload, data_schema, ApiSpec.spec())
  end
end
