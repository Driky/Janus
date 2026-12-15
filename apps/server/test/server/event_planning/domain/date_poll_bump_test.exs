defmodule Server.EventPlanning.Domain.DatePollBumpTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Server.EventPlanning.BumpScheduleGenerators

  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollBumpDue
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.TimeZone

  @poll_id DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01")
  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  # Opened ten days and an hour before its deadline.
  @opened_at ~U[2027-05-30 15:00:00Z]
  @deadline ~U[2027-06-09 16:00:00Z]
  @recorded [%DatePollBumpDue{event_id: @event_id, date_poll_id: @poll_id}]

  describe "bump/2" do
    for {days, bump_at} <- [
          {1, ~U[2027-06-08 16:00:00Z]},
          {2, ~U[2027-06-07 16:00:00Z]},
          {3, ~U[2027-06-06 16:00:00Z]}
        ] do
      test "bumps an open poll #{days} times 24 hours before its deadline" do
        poll = poll()
        bump_at = unquote(Macro.escape(bump_at))

        assert DatePoll.bump(poll, bump_at) == {:ok, %{poll | last_bump_at: bump_at}, @recorded}
      end
    end

    # The job runs every minute, and a server may be back late: the bump is
    # recorded for the instant it was due at, up to an hour after it.
    for {label, now} <- [
          {"a minute late", ~U[2027-06-07 16:01:00.123456Z]},
          {"an hour late", ~U[2027-06-07 17:00:00.000000Z]}
        ] do
      test "bumps a poll #{label}, for the instant the bump was due at" do
        poll = poll()
        bump_at = ~U[2027-06-07 16:00:00Z]

        assert DatePoll.bump(poll, unquote(Macro.escape(now))) ==
                 {:ok, %{poll | last_bump_at: bump_at}, @recorded}
      end
    end

    # With an hour of grace, two bumps of a poll are recorded at least 23
    # hours apart.
    for {label, overrides, now} <- [
          {"over an hour after its bump instant", [], ~U[2027-06-07 17:00:00.000001Z]},
          {"just before its bump instant", [], ~U[2027-06-07 15:59:59.999999Z]},
          {"four times 24 hours before its deadline, its bump setting the last 3 days", [],
           ~U[2027-06-05 16:00:00Z]},
          {"at its deadline", [], @deadline},
          {"after its deadline", [], ~U[2027-06-09 16:00:01Z]},
          {"less than 24 hours after it opened", [opened_at: ~U[2027-06-07 16:00:01Z]],
           ~U[2027-06-08 16:00:00Z]},
          {"already bumped for that instant", [last_bump_at: ~U[2027-06-07 16:00:00Z]],
           ~U[2027-06-07 16:01:00Z]}
        ] do
      test "refuses a poll #{label}" do
        poll = poll(unquote(Macro.escape(overrides)))

        assert DatePoll.bump(poll, unquote(Macro.escape(now))) == {:error, :no_bump_due}
      end
    end

    test "refuses a closed poll at its bump instant" do
      closed = poll(status: :closed, closed_reason: :organizer)
      bump_at = ~U[2027-06-07 16:00:00Z]

      assert DatePoll.bump(closed, bump_at) == {:error, :not_open}
    end

    test "bumps a poll 24 hours after it opened, not earlier" do
      opened_at = ~U[2027-06-07 16:00:00Z]
      bump_at = ~U[2027-06-08 16:00:00Z]
      poll = poll(opened_at: opened_at)

      assert DatePoll.bump(poll, bump_at) == {:ok, %{poll | last_bump_at: bump_at}, @recorded}
    end

    test "bumps a poll the day after its last bump" do
      bump_at = ~U[2027-06-08 16:00:00Z]
      poll = poll(last_bump_at: ~U[2027-06-07 16:00:00Z])

      assert DatePoll.bump(poll, bump_at) == {:ok, %{poll | last_bump_at: bump_at}, @recorded}
    end

    # Opened ten days and an hour before its deadline: its first bump is
    # nine whole days before it, 25 hours after it opened.
    test "bumps a poll with Bump every day on every day before its deadline, from 24 hours after it opened" do
      poll = poll(bump_every_day: true)
      days_before = 1..11

      bumped =
        for days <- days_before,
            now = DateTime.add(@deadline, -days, :day),
            match?({:ok, _bumped, _recorded}, DatePoll.bump(poll, now)),
            do: days

      assert bumped == Enum.to_list(1..9)
    end

    # The clocks of Paris go forward on 2027-03-28: a bump instant counts
    # elapsed hours, so that day's is 24 hours before the deadline.
    test "counts 24 hours before the deadline across a clock change" do
      deadline = ~U[2027-03-28 16:00:00Z]
      bump_at = ~U[2027-03-27 16:00:00Z]
      poll = poll(deadline_at: deadline, opened_at: ~U[2027-03-20 12:00:00Z])

      assert DatePoll.bump(poll, bump_at) == {:ok, %{poll | last_bump_at: bump_at}, @recorded}
    end
  end

  # The bot relies on it: it lets go of a bump recorded more than an hour
  # ago, so two it posts are at least 22 hours apart.
  property "records two bumps of a poll at least 23 hours apart, each for an instant of its own, whenever it runs" do
    least_apart_us = 23 * 60 * 60 * 1_000_000

    check all schedule <- bump_schedule(),
              runs <- list_of(run_instant(schedule), min_length: 2, max_length: 40) do
      {_poll, bumps} =
        runs
        |> Enum.sort(DateTime)
        |> Enum.reduce({poll(Map.to_list(schedule)), []}, &run/2)

      {recorded_at, bump_instants} = Enum.unzip(bumps)

      assert Enum.all?(gaps_us(recorded_at), &(&1 >= least_apart_us))
      assert bump_instants == Enum.uniq(bump_instants)
    end
  end

  # One run of the job at `now`, on the poll the runs before it left and
  # the bumps they recorded, the last first.
  defp run(now, {poll, bumps}) do
    case DatePoll.bump(poll, now) do
      {:ok, bumped, _recorded} -> {bumped, [{now, bumped.last_bump_at} | bumps]}
      {:error, :no_bump_due} -> {poll, bumps}
    end
  end

  defp gaps_us(latest_first) do
    latest_first
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [later, earlier] -> DateTime.diff(later, earlier, :microsecond) end)
  end

  defp poll(overrides \\ []) do
    struct!(
      %DatePoll{
        id: @poll_id,
        event_id: @event_id,
        status: :open,
        opened_at: @opened_at,
        deadline_at: @deadline,
        duration: EventDuration.new!(180),
        time_zone: TimeZone.new!("Europe/Paris"),
        bump_every_day: false,
        options: [
          %DateOption{
            id: DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02"),
            starts_at: ~U[2027-06-12 16:00:00Z]
          },
          %DateOption{
            id: DateOptionId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03"),
            starts_at: ~U[2027-06-13 16:00:00Z]
          }
        ]
      },
      overrides
    )
  end
end
