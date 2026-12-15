defmodule Server.EventPlanning.BumpScheduleGenerators do
  @moduledoc """
  StreamData generators of when a date poll opened, its deadline and its
  settings, and of the instants the poll bump job runs at, most of them
  on or around the poll's whole days before its deadline, in the hour of
  grace after them, or in the two hours past it.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnitProperties
  import StreamData

  @opened_around ~U[2027-03-20 12:00:00Z]
  @day_s 24 * 60 * 60
  @longest_days 12

  @type schedule :: %{
          opened_at: DateTime.t(),
          deadline_at: DateTime.t(),
          bump_every_day: boolean(),
          auto_accept: boolean()
        }

  @doc """
  When a poll opened, its deadline, at most 12 days later, its bump
  setting, and whether its clear leader is auto-accepted, which changes no
  bump. Whole days between the two, where the first bump is allowed or
  not by a second, come often.
  """
  @spec bump_schedule() :: StreamData.t(schedule())
  def bump_schedule do
    gen all opened_after_s <- integer(0..@day_s),
            days <- integer(0..@longest_days),
            beyond_s <- one_of([member_of([-1, 0, 1]), integer(0..@day_s)]),
            bump_every_day <- boolean(),
            auto_accept <- boolean() do
      opened_at = DateTime.add(@opened_around, opened_after_s, :second)
      open_s = max(days * @day_s + beyond_s, 1)

      %{
        opened_at: opened_at,
        deadline_at: DateTime.add(opened_at, open_s, :second),
        bump_every_day: bump_every_day,
        auto_accept: auto_accept
      }
    end
  end

  @doc """
  An instant the job runs at, in microseconds, from a day before the poll
  of `schedule` opened, at the earliest, to its deadline and past it.
  """
  @spec run_instant(schedule()) :: StreamData.t(DateTime.t())
  def run_instant(%{deadline_at: deadline_at}) do
    hour_us = 60 * 60 * 1_000_000

    gen all days_before <- integer(0..(@longest_days + 1)),
            late_us <-
              one_of([
                member_of([-1, 0, 1, hour_us - 1, hour_us, hour_us + 1]),
                integer(0..hour_us),
                integer(0..(3 * hour_us)),
                integer(0..(24 * hour_us))
              ]) do
      deadline_at
      |> DateTime.add(-days_before * @day_s, :second)
      |> DateTime.add(late_us, :microsecond)
    end
  end
end
