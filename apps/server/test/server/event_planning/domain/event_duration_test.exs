defmodule Server.EventPlanning.Domain.EventDurationTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.EventDuration

  # Thirty days, for a trip.
  @max_minutes 43_200

  property "keeps a duration of 1 minute to 30 days, in minutes" do
    check all minutes <- integer(1..@max_minutes) do
      assert {:ok, %EventDuration{minutes: ^minutes}} = EventDuration.new(minutes)
    end
  end

  property "rejects a duration under 1 minute or over 30 days, and anything that is not a whole number of minutes" do
    invalid =
      one_of([
        integer(-@max_minutes..0),
        integer((@max_minutes + 1)..(@max_minutes * 10)),
        float(min: 1.0, max: 100.0),
        string(:alphanumeric),
        constant(nil)
      ])

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = EventDuration.new(value)
    end
  end
end
