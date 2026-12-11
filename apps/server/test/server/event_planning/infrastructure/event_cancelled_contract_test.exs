defmodule Server.EventPlanning.Infrastructure.EventCancelledContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventCancelled
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's EventCancelledData, IDs only,
  # the event's and the organizer's who cancelled it.
  test "maps EventCancelled to a payload the spec's EventCancelledData takes, naming the event and the organizer" do
    event_cancelled = %EventCancelled{
      event_id: EventId.new!(@event_id),
      person_id: PersonId.new!(@person_id)
    }

    expected_type = "EventCancelled"
    expected_payload = %{"event_id" => @event_id, "person_id" => @person_id}
    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/EventCancelledData"}

    payload =
      event_cancelled |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(event_cancelled), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, person_id: @person_id}}}
  end
end
