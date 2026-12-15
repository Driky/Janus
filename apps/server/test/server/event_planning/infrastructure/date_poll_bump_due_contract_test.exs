defmodule Server.EventPlanning.Infrastructure.DatePollBumpDueContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.DatePollBumpDue
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's DatePollBumpDueData, the IDs
  # of the event and the poll a bump is due for.
  test "maps DatePollBumpDue to a payload the spec's DatePollBumpDueData takes" do
    date_poll_bump_due = %DatePollBumpDue{
      event_id: EventId.new!(@event_id),
      date_poll_id: DatePollId.new!(@date_poll_id)
    }

    expected_type = "DatePollBumpDue"
    expected_payload = %{"event_id" => @event_id, "date_poll_id" => @date_poll_id}
    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/DatePollBumpDueData"}

    payload = date_poll_bump_due |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(date_poll_bump_due), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, date_poll_id: @date_poll_id}}}
  end
end
