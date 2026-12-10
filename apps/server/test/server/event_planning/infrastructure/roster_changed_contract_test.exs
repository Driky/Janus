defmodule Server.EventPlanning.Infrastructure.RosterChangedContractTest do
  use ExUnit.Case, async: true

  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.RosterChanged

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"

  # The outbox row the bot's domain event stream reads: the spec's
  # RosterChanged, whose RosterChangedData holds the event's ID only, so a
  # consumer reloads the roster it needs.
  test "maps RosterChanged to the spec's RosterChanged, naming the event only" do
    roster_changed = %RosterChanged{event_id: EventId.new!(@event_id)}
    expected_type = "RosterChanged"
    expected_payload = %{event_id: @event_id}

    assert {Contract.type(roster_changed), Contract.payload(roster_changed)} ==
             {expected_type, expected_payload}
  end
end
