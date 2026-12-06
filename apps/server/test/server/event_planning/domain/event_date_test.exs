defmodule Server.EventPlanning.Domain.EventDateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.EventDate

  # Yesterday in UTC is still today somewhere on earth, since no inhabited
  # zone is more than a day behind UTC.
  property "keeps a day from yesterday in UTC on" do
    check all today <- day(),
              days_ahead <- integer(-1..3_650) do
      date = Date.add(today, days_ahead)

      assert {:ok, %EventDate{value: ^date}} = EventDate.new(date, today)
    end
  end

  property "rejects a day before yesterday in UTC, which is past everywhere on earth" do
    check all today <- day(),
              days_behind <- integer(2..3_650) do
      date = Date.add(today, -days_behind)

      assert {:error, {:invalid, _message}} = EventDate.new(date, today)
    end
  end

  # A calendar day from about year 11 to about 9989, so ten years before
  # and after it are still within the years 1 to 9999 that ISO 8601 dates
  # take.
  defp day do
    map(integer(3_651..3_648_000), &Date.add(~D[0001-01-01], &1 - 1))
  end
end
