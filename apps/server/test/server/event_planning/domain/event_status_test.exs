defmodule Server.EventPlanning.Domain.EventStatusTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.EventStatus

  # The lifecycle of docs/design.md, "Event lifecycle", in its order, with
  # Cancelled, reachable from any status before took_place, last.
  test "lists the statuses of the event lifecycle in their order" do
    expected_statuses = [
      :draft,
      :gauging_interest,
      :picking_a_date,
      :scheduled,
      :took_place,
      :settling_up,
      :done,
      :cancelled
    ]

    assert EventStatus.all() == expected_statuses
  end
end
