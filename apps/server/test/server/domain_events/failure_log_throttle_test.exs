defmodule Server.DomainEvents.FailureLogThrottleTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.DomainEvents.FailureLogThrottle

  @interval :timer.minutes(10)
  @start ~U[2026-12-01 10:00:00.000000Z]
  @key {42, :retry}
  @error %RuntimeError{message: "the write of the frozen record failed"}

  # Any exception but a Postgres one is told apart by its message too, so
  # another failure of the same module is not hidden behind the first.
  test "logs in full an exception of the same module as the last one logged but with another exception message" do
    first_at = @start
    second_at = DateTime.add(@start, 5, :second)
    other_error = %RuntimeError{message: "the alert of the frozen record failed"}

    {_verdict, throttle} = one_run(FailureLogThrottle.new(), @error, first_at)
    {verdict, _throttle} = one_run(throttle, other_error, second_at)

    assert verdict == :full
  end

  # A failure that alternates between two errors (a lock wait timing out
  # between runs where a constraint refuses the write) logs each of them
  # in full once, not at every run.
  test "logs each of two errors alternating within the interval in full once, then nothing" do
    first_at = @start
    second_at = DateTime.add(@start, 5, :second)
    third_at = DateTime.add(@start, 10, :second)
    other_error = %RuntimeError{message: "the lock on the frozen record timed out"}

    {first, throttle} = one_run(FailureLogThrottle.new(), @error, first_at)
    {second, throttle} = one_run(throttle, other_error, second_at)
    {third, _throttle} = one_run(throttle, @error, third_at)

    assert [first, second, third] == [:full, :full, :quiet]
  end

  # A retry or alert keeps only the errors that failed within one
  # interval, so one failing with a new error at every run does not grow
  # the throttle without end: an error whose last failure is an interval
  # old is forgotten at the next failure, and logged in full again if it
  # comes back.
  test "logs in full again an error forgotten once another failed an interval after its last failure" do
    first_at = @start
    second_at = DateTime.add(@start, @interval, :millisecond)
    third_at = DateTime.add(second_at, 5, :second)
    other_error = %RuntimeError{message: "the lock on the frozen record timed out"}

    {_first, throttle} = one_run(FailureLogThrottle.new(), @error, first_at)
    {_second, throttle} = one_run(throttle, other_error, second_at)
    {third, _throttle} = one_run(throttle, @error, third_at)

    assert third == :full
  end

  # Two errors alternating at every run: the other error can fail right
  # at the interval past the first one's last line, before the first one
  # fails again for its short line. It failed within the interval, so it
  # is still held, and its next failure is no full log.
  test "logs a short line for an error that failed within the interval though its last line is an interval old" do
    first_at = @start
    quiet_at = DateTime.add(@start, @interval - :timer.seconds(10), :millisecond)
    other_at = DateTime.add(@start, @interval, :millisecond)
    again_at = DateTime.add(other_at, 5, :second)
    failures_since = 2
    other_error = %RuntimeError{message: "the lock on the frozen record timed out"}

    {_first, throttle} = one_run(FailureLogThrottle.new(), @error, first_at)
    {_quiet, throttle} = one_run(throttle, @error, quiet_at)
    {_other, throttle} = one_run(throttle, other_error, other_at)
    {verdict, _throttle} = one_run(throttle, @error, again_at)

    assert verdict == {:repeated, first_at, failures_since}
  end

  # The job's now is the wall clock, which NTP can step back: a failure
  # before the last line would otherwise stay quiet for the step on top
  # of the interval.
  test "logs a short line for the same error failing again before its last line" do
    first_at = @start
    stepped_back_at = DateTime.add(@start, -1, :hour)
    failures_since = 1

    {_first, throttle} = one_run(FailureLogThrottle.new(), @error, first_at)
    {verdict, _throttle} = one_run(throttle, @error, stepped_back_at)

    assert verdict == {:repeated, first_at, failures_since}
  end

  # The short line of a stepped-back clock is the error's last line from
  # then on: were the later instant kept, every run until the clock caught
  # up with it would log a short line, about 720 for a step of an hour.
  test "logs nothing for the same error again within the interval after the short line of a stepped-back clock" do
    first_at = @start
    stepped_back_at = DateTime.add(@start, -1, :hour)
    next_run_at = DateTime.add(stepped_back_at, 5, :second)

    {_first, throttle} = one_run(FailureLogThrottle.new(), @error, first_at)
    {_stepped_back, throttle} = one_run(throttle, @error, stepped_back_at)
    {verdict, _throttle} = one_run(throttle, @error, next_run_at)

    assert verdict == :quiet
  end

  # One failure repeating at one run after another, the runs any time
  # apart, from none to several intervals (runs held up by the database
  # away for a while), and often right at the interval's bound, which is
  # inclusive.
  property "logs a failure repeating with the same error in full once, then once per interval, counting since the full log" do
    gap = one_of([integer(0..(3 * @interval)), member_of([0, @interval - 1, @interval])])

    check all gaps <- list_of(gap, max_length: 40) do
      verdicts = verdicts(failed_at(gaps))
      [{_first_at, first} | later] = verdicts
      logged_at = for {at, verdict} <- verdicts, verdict != :quiet, do: at

      assert first == :full
      refute Enum.any?(later, &match?({_at, :full}, &1))
      assert Enum.all?(Enum.zip(logged_at, tl(logged_at)), &spaced?/1)
      assert Enum.all?(quiet_with_last_line(verdicts), &within_interval?/1)
      assert Enum.all?(Enum.with_index(verdicts), &counted_since_full?/1)
    end
  end

  # The instants of the failures: the first at @start, each later one a
  # gap after the one before.
  defp failed_at(gaps) do
    Enum.scan([0 | gaps], &(&1 + &2)) |> Enum.map(&DateTime.add(@start, &1, :millisecond))
  end

  # One run of the retry job in which @key fails with error at now.
  defp one_run(throttle, error, now) do
    run = FailureLogThrottle.start_run(throttle)
    {verdict, run} = FailureLogThrottle.failed(run, @key, error, now, @interval)
    {verdict, FailureLogThrottle.end_run(run)}
  end

  # Each failure with its verdict, each in a run of its own.
  defp verdicts(failed_at) do
    {verdicts, _throttle} =
      Enum.map_reduce(failed_at, FailureLogThrottle.new(), fn now, throttle ->
        {verdict, throttle} = one_run(throttle, @error, now)
        {{now, verdict}, throttle}
      end)

    verdicts
  end

  defp spaced?({earlier, later}), do: DateTime.diff(later, earlier, :millisecond) >= @interval

  # Each quiet failure, with the instant of the last line logged before it.
  defp quiet_with_last_line(verdicts) do
    {quiet, _last_line_at} =
      Enum.flat_map_reduce(verdicts, nil, fn
        {at, :quiet}, last_line_at -> {[{at, last_line_at}], last_line_at}
        {at, _logged}, _last_line_at -> {[], at}
      end)

    quiet
  end

  defp within_interval?({at, last_line_at}),
    do: DateTime.diff(at, last_line_at, :millisecond) < @interval

  # The failure at index i is the i-th since the full log, the first.
  defp counted_since_full?({{_at, {:repeated, full_at, failures_since}}, index}),
    do: full_at == @start and failures_since == index

  defp counted_since_full?({{_at, _full_or_quiet}, _index}), do: true
end
