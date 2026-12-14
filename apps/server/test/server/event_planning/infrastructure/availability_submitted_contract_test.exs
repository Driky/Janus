defmodule Server.EventPlanning.Infrastructure.AvailabilitySubmittedContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.AvailabilitySubmitted
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's AvailabilitySubmittedData, the
  # IDs of the event, the poll voted on and the participant who cast the first
  # ballot.
  test "maps AvailabilitySubmitted to a payload the spec's AvailabilitySubmittedData takes" do
    availability = %AvailabilitySubmitted{
      event_id: EventId.new!(@event_id),
      date_poll_id: DatePollId.new!(@date_poll_id),
      person_id: PersonId.new!(@person_id)
    }

    expected_type = "AvailabilitySubmitted"

    expected_payload = %{
      "event_id" => @event_id,
      "date_poll_id" => @date_poll_id,
      "person_id" => @person_id
    }

    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/AvailabilitySubmittedData"}

    payload = availability |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(availability), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, date_poll_id: @date_poll_id, person_id: @person_id}}}
  end
end
