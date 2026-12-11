defmodule Server.EventPlanning.Infrastructure.ParticipationDeclinedContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.ParticipationDeclined
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's ParticipationDeclinedData, IDs
  # only, the event's and the Person's who answered Can't make it.
  test "maps ParticipationDeclined to a payload the spec's ParticipationDeclinedData takes, naming the event and the Person" do
    participation_declined = %ParticipationDeclined{
      event_id: EventId.new!(@event_id),
      person_id: PersonId.new!(@person_id)
    }

    expected_type = "ParticipationDeclined"
    expected_payload = %{"event_id" => @event_id, "person_id" => @person_id}
    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/ParticipationDeclinedData"}

    payload =
      participation_declined |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(participation_declined), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, person_id: @person_id}}}
  end
end
