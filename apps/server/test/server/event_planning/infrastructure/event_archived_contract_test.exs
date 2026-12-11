defmodule Server.EventPlanning.Infrastructure.EventArchivedContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventArchived
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's EventArchivedData, the
  # event's ID only.
  test "maps EventArchived to a payload the spec's EventArchivedData takes, naming the event" do
    event_archived = %EventArchived{event_id: EventId.new!(@event_id)}
    expected_type = "EventArchived"
    expected_payload = %{"event_id" => @event_id}
    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/EventArchivedData"}

    payload =
      event_archived |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(event_archived), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload, {:ok, %{event_id: @event_id}}}
  end
end
