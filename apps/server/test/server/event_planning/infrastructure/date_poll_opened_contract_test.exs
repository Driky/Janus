defmodule Server.EventPlanning.Infrastructure.DatePollOpenedContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.DatePollOpened
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's DatePollOpenedData, the IDs of
  # the event, the poll opened and the organizer who opened it.
  test "maps DatePollOpened to a payload the spec's DatePollOpenedData takes" do
    date_poll_opened = %DatePollOpened{
      event_id: EventId.new!(@event_id),
      date_poll_id: DatePollId.new!(@date_poll_id),
      person_id: PersonId.new!(@person_id)
    }

    expected_type = "DatePollOpened"

    expected_payload = %{
      "event_id" => @event_id,
      "date_poll_id" => @date_poll_id,
      "person_id" => @person_id
    }

    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/DatePollOpenedData"}

    payload = date_poll_opened |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(date_poll_opened), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, date_poll_id: @date_poll_id, person_id: @person_id}}}
  end
end
