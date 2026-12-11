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

  # Counted as the parked stream messages are, by consumer: the freeze is
  # visible at once, the alert is the one to alert on. A freeze is counted
  # by its cause too, since a freeze for order is expected whenever two
  # commands on one Event race.
  for {metric_name, expected_tags, expected_description} <- [
        {[:server, :domain_events, :frozen_event, :frozen, :count], [:consumer, :cause],
         "Stream messages that froze their Event, or found it frozen: by cause, critical_failure (a critical handler of their consumer failed on it) or out_of_order (an early stream message the consumer held back)"},
        {[:server, :domain_events, :frozen_event, :resumed, :count], [:consumer],
         "Frozen Events that resumed, every stream message held back for them handled or dismissed"},
        {[:server, :domain_events, :frozen_event, :alert, :count], [:consumer],
         "Frozen Events whose head failed too many automatic retries, once per frozen Event: the one to alert on"}
      ] do
    test "counts #{Enum.join(metric_name, ".")} by #{Enum.join(expected_tags, " and ")}" do
      metric_name = unquote(metric_name)
      expected_tags = unquote(expected_tags)
      expected_description = unquote(expected_description)

      assert %Telemetry.Metrics.Counter{description: ^expected_description, tags: ^expected_tags} =
               Enum.find(ServerWeb.Telemetry.metrics(), &(&1.name == metric_name))
    end
  end

  # Counted by consumer: a crash of a durable consumer that runs in the
  # server, before a third in a row parks the domain event.
  test "counts the crashes of the handlers of durable consumers by consumer" do
    metric_name = [:server, :domain_events, :consumer, :crash, :count]

    expected_description =
      "Crashes of the handler of a durable consumer that runs in the server, each one " <>
        "counted before the third in a row parks the domain event"

    assert %Telemetry.Metrics.Counter{description: ^expected_description, tags: [:consumer]} =
             Enum.find(ServerWeb.Telemetry.metrics(), &(&1.name == metric_name))
  end

  # Summed: how many events that took place with no expenses the policy
  # archived as done.
  test "sums the events the archiving policy archived" do
    metric_name = [:server, :event_planning, :archiving, :archived, :count]

    expected_description =
      "Events that took place with no expenses the archiving policy archived as done"

    assert %Telemetry.Metrics.Sum{description: ^expected_description} =
             Enum.find(ServerWeb.Telemetry.metrics(), &(&1.name == metric_name))
  end
end
