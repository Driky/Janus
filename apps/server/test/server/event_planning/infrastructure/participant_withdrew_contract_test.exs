defmodule Server.EventPlanning.Infrastructure.ParticipantWithdrewContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.ParticipantWithdrew
  alias Server.EventPlanning.Domain.PersonId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's ParticipantWithdrewData, IDs
  # only, the event's and the Person's who withdrew.
  test "maps ParticipantWithdrew to a payload the spec's ParticipantWithdrewData takes, naming the event and the Person" do
    participant_withdrew = %ParticipantWithdrew{
      event_id: EventId.new!(@event_id),
      person_id: PersonId.new!(@person_id)
    }

    expected_type = "ParticipantWithdrew"
    expected_payload = %{"event_id" => @event_id, "person_id" => @person_id}
    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/ParticipantWithdrewData"}

    payload =
      participant_withdrew |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(participant_withdrew), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, person_id: @person_id}}}
  end
end
