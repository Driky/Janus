defmodule Server.EventPlanning.Infrastructure.DatePollClosedContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.DatePollClosed
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventId
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @date_poll_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's DatePollClosedData, the IDs of
  # the event and the poll closed, and why it closed.
  test "maps DatePollClosed to a payload the spec's DatePollClosedData takes" do
    date_poll_closed = %DatePollClosed{
      event_id: EventId.new!(@event_id),
      date_poll_id: DatePollId.new!(@date_poll_id),
      reason: :deadline
    }

    expected_type = "DatePollClosed"

    expected_payload = %{
      "event_id" => @event_id,
      "date_poll_id" => @date_poll_id,
      "reason" => "deadline"
    }

    spec = ApiSpec.spec()
    data_schema = %Reference{"$ref": "#/components/schemas/DatePollClosedData"}

    payload = date_poll_closed |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

    assert {Contract.type(date_poll_closed), payload,
            OpenApiSpex.cast_value(payload, data_schema, spec)} ==
             {expected_type, expected_payload,
              {:ok, %{event_id: @event_id, date_poll_id: @date_poll_id, reason: "deadline"}}}
  end
end
