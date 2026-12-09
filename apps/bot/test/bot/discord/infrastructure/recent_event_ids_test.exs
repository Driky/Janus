defmodule Bot.Discord.Infrastructure.RecentEventIdsTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.RecentEventIds

  test "remembers an envelope ID it was given" do
    capacity = 2
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    other_event_id = "0193f1a2-7b3c-7def-8123-000000000000"

    ids = capacity |> RecentEventIds.new() |> RecentEventIds.put(event_id)

    assert RecentEventIds.member?(ids, event_id)
    refute RecentEventIds.member?(ids, other_event_id)
  end

  test "forgets the oldest envelope ID once it holds more than its capacity" do
    capacity = 2
    oldest = "0193f1a2-7b3c-7def-8123-000000000001"
    middle = "0193f1a2-7b3c-7def-8123-000000000002"
    newest = "0193f1a2-7b3c-7def-8123-000000000003"

    ids =
      capacity
      |> RecentEventIds.new()
      |> RecentEventIds.put(oldest)
      |> RecentEventIds.put(middle)
      |> RecentEventIds.put(newest)

    refute RecentEventIds.member?(ids, oldest)
    assert RecentEventIds.member?(ids, middle)
    assert RecentEventIds.member?(ids, newest)
  end
end
