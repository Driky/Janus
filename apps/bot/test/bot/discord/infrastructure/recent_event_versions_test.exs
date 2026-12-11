defmodule Bot.Discord.Infrastructure.RecentEventVersionsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Infrastructure.RecentEventVersions

  # A late domain event lowers nothing: the Event's successors ran.
  test "keeps the highest Event version dispatched for an Event" do
    capacity = 2
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    highest = 5
    late = 4

    versions =
      capacity
      |> RecentEventVersions.new()
      |> RecentEventVersions.put(event_id, highest)
      |> RecentEventVersions.put(event_id, late)

    assert RecentEventVersions.last(versions, event_id) == highest
  end

  # An Event that keeps changing stays, whenever it was first seen.
  test "forgets the Event seen least recently once it holds more than its capacity" do
    capacity = 2
    first_seen = "0193f1a2-7b3c-7def-8123-000000000001"
    seen_once = "0193f1a2-7b3c-7def-8123-000000000002"
    newest = "0193f1a2-7b3c-7def-8123-000000000003"

    versions =
      capacity
      |> RecentEventVersions.new()
      |> RecentEventVersions.put(first_seen, 1)
      |> RecentEventVersions.put(seen_once, 1)
      |> RecentEventVersions.put(first_seen, 2)
      |> RecentEventVersions.put(newest, 1)

    assert {RecentEventVersions.last(versions, first_seen),
            RecentEventVersions.last(versions, seen_once),
            RecentEventVersions.last(versions, newest)} == {2, nil, 1}
  end

  # A reference model: a list of the Events in the order they were seen,
  # most recent first, cut at the capacity after each put (an Event
  # forgotten starts over), each with its highest version.
  property "agrees with a list of the Events seen most recently, cut at its capacity" do
    # A few Events, so that they come back and get evicted in one run.
    event_ids = for n <- 1..6, do: "0193f1a2-7b3c-7def-8123-00000000000#{n}"

    check all capacity <- integer(1..4),
              puts <- list_of(tuple({member_of(event_ids), integer(1..20)}), max_length: 40) do
      versions =
        Enum.reduce(puts, RecentEventVersions.new(capacity), fn {event_id, version}, acc ->
          RecentEventVersions.put(acc, event_id, version)
        end)

      model =
        puts
        |> Enum.reduce([], fn {event_id, version}, seen ->
          highest =
            case List.keyfind(seen, event_id, 0) do
              {^event_id, last} -> max(last, version)
              nil -> version
            end

          Enum.take([{event_id, highest} | List.keydelete(seen, event_id, 0)], capacity)
        end)
        |> Map.new()

      assert Map.new(event_ids, &{&1, RecentEventVersions.last(versions, &1)}) ==
               Map.new(event_ids, &{&1, Map.get(model, &1)})
    end
  end
end
