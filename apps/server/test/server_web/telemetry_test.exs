defmodule ServerWeb.TelemetryTest do
  use ExUnit.Case, async: true

  # The description is what a reporter, once one is wired, shows the Janus
  # admin, and what a reader of metrics/0 sees, in the glossary's words.
  test "describes the held-back count as domain event streams the visibility horizon held back" do
    metric_name = [:server, :domain_events, :stream, :held_back, :count]

    expected_description =
      "Domain event streams held back by the visibility horizon past their warning " <>
        "threshold, once per stall"

    assert %{description: ^expected_description} =
             Enum.find(ServerWeb.Telemetry.metrics(), &(&1.name == metric_name))
  end

  # Summed over runs: how many events the scheduler marked as took place,
  # so a reporter shows the follow-ups the scheduler unlocked.
  test "sums the events the scheduler marked as took place" do
    metric_name = [:server, :event_planning, :took_place, :marked, :count]

    expected_description =
      "Scheduled events the scheduler marked as took place, their end having passed"

    assert %Telemetry.Metrics.Sum{description: ^expected_description} =
             Enum.find(ServerWeb.Telemetry.metrics(), &(&1.name == metric_name))
  end
end
