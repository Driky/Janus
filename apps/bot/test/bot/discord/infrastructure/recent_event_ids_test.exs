defmodule Bot.Discord.Infrastructure.RecentEventIdsTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.RecentEventIds

  test "remembers an event ID it was given" do
    capacity = 2
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    other_event_id = "0193f1a2-7b3c-7def-8123-000000000000"

    ids = capacity |> RecentEventIds.new() |> RecentEventIds.put(event_id)

    assert RecentEventIds.member?(ids, event_id)
    refute RecentEventIds.member?(ids, other_event_id)
  end
end
