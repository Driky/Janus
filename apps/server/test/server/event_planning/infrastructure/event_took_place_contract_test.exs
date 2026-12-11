defmodule Server.EventPlanning.Infrastructure.EventTookPlaceContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventTookPlace
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's EventTookPlaceData, the
  # event's ID only.
  test "maps EventTookPlace to a payload the spec's EventTookPlaceData takes, naming the event" do
    event_took_place = %EventTookPlace{event_id: EventId.new!(@event_id)}
    expected_type = "EventTookPlace"
    expected_payload = %{"event_id" => @event_id}
    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/EventTookPlaceData"}

    payload =
      event_took_place |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(event_took_place), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload, {:ok, %{event_id: @event_id}}}
  end
end
