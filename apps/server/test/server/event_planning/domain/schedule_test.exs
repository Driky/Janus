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

    {:ok, schedule} = Schedule.new(starts_at_local, @paris, duration, @now)

    assert {schedule.starts_at_local, schedule.time_zone, schedule.duration} ==
             {starts_at_local, @paris, duration}

    assert {schedule.starts_at, schedule.ends_at} == {expected_starts_at, expected_ends_at}
  end

  # Paris moves its clocks from 02:00 to 03:00 on March 28, 2027, so no
  # one there ever reads 02:30 that night.
  test "rejects a local start that does not exist in the zone, skipped by a change of clocks" do
    starts_at_local = ~N[2027-03-28 02:30:00]
    duration = EventDuration.new!(60)

    assert {:error, {:invalid, _message}} =
             Schedule.new(starts_at_local, @paris, duration, @now)
  end
end
