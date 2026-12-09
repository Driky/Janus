defmodule ServerWeb.TelemetryTest do
  use ExUnit.Case, async: true

  # A reporter shows a metric's description to the Janus admin, who reads
  # it in the glossary's words.
  test "describes the held-back count as domain event streams the visibility horizon held back" do
    metric_name = [:server, :domain_events, :stream, :held_back, :count]

    expected_description =
      "Domain event streams held back by the visibility horizon past their warning " <>
        "threshold, once per stall"

    metric = Enum.find(ServerWeb.Telemetry.metrics(), &(&1.name == metric_name))

    assert metric.description == expected_description
  end
end
