defmodule ServerWeb.Schemas.EventTest do
  use ExUnit.Case, async: true

  alias ServerWeb.ApiSpec

  # The lifecycle in the design, whole, so the clients never meet a status
  # the contract did not announce when a later story adds a state.
  test "the Event's status lists every state of the event lifecycle" do
    expected_statuses = [
      "draft",
      "gauging_interest",
      "picking_a_date",
      "scheduled",
      "took_place",
      "settling_up",
      "done",
      "cancelled"
    ]

    event = ApiSpec.spec().components.schemas["Event"]

    assert event.properties.status.enum == expected_statuses
  end
end
