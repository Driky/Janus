defmodule Server.EventPlanning.Domain.ScheduleTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.Schedule
  alias Server.EventPlanning.Domain.TimeZone

  @paris TimeZone.new!("Europe/Paris")
  @now ~U[2026-12-06 12:00:00Z]

  # Paris is on UTC+1 in March, before its clocks go forward.
  test "derives the start and end in UTC from the local start, the zone and the duration" do
    starts_at_local = ~N[2027-03-14 19:30:00]
    duration = EventDuration.new!(150)
    expected_starts_at = ~U[2027-03-14 18:30:00Z]
    expected_ends_at = ~U[2027-03-14 21:00:00Z]

    {:ok, schedule} = Schedule.from_local(starts_at_local, @paris, duration, @now)

    assert {schedule.starts_at, schedule.time_zone, schedule.duration} ==
             {expected_starts_at, @paris, duration}

    assert Schedule.ends_at(schedule) == expected_ends_at
  end

  # Paris moves its clocks from 02:00 to 03:00 on March 28, 2027, so no
  # one there ever reads 02:30 that night.
  test "rejects a local start that does not exist in the zone, skipped by a change of clocks" do
    starts_at_local = ~N[2027-03-28 02:30:00]
    duration = EventDuration.new!(60)

    assert {:error, {:invalid, _message}} =
             Schedule.from_local(starts_at_local, @paris, duration, @now)
  end

  # Paris moves its clocks back from 03:00 to 02:00 on October 31, 2027,
  # so 02:30 comes twice: first on summer time (UTC+2), then on winter
  # time (UTC+1).
  test "takes the earlier instant of a local start that comes twice, when the clocks go back" do
    starts_at_local = ~N[2027-10-31 02:30:00]
    duration = EventDuration.new!(60)
    expected_starts_at = ~U[2027-10-31 00:30:00Z]

    {:ok, schedule} = Schedule.from_local(starts_at_local, @paris, duration, @now)

    assert schedule.starts_at == expected_starts_at
  end

  # 13:01 in Paris, on UTC+1 in December, is 12:01 UTC: a minute ago.
  test "rejects a start before now" do
    now = ~U[2026-12-06 12:02:00Z]
    starts_at_local = ~N[2026-12-06 13:01:00]
    duration = EventDuration.new!(60)

    assert {:error, {:invalid, _message}} =
             Schedule.from_local(starts_at_local, @paris, duration, now)
  end

  # A start is stated to the minute, the current instant is not: once the
  # start's minute has begun, the start has passed.
  test "rejects a start a second before now" do
    now = ~U[2026-12-06 12:01:01Z]
    starts_at_local = ~N[2026-12-06 13:01:00]
    duration = EventDuration.new!(60)

    assert {:error, {:invalid, _message}} =
             Schedule.from_local(starts_at_local, @paris, duration, now)
  end

  test "keeps a start at this very minute" do
    now = ~U[2026-12-06 12:01:00Z]
    starts_at_local = ~N[2026-12-06 13:01:00]
    duration = EventDuration.new!(60)

    assert {:ok, %Schedule{starts_at: ^now}} =
             Schedule.from_local(starts_at_local, @paris, duration, now)
  end
end
