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
end
