defmodule Server.EventPlanning.Domain.DatePollTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.DatePoll

  @now ~U[2026-12-06 12:00:00Z]
  @saturday ~U[2027-06-12 16:00:00Z]
  @sunday ~U[2027-06-13 16:00:00Z]
  @deadline ~U[2027-06-09 16:00:00Z]

  # Several options may fall on one day: an option is a day and a time.
  test "takes two date options on the same day at different times" do
    saturday_evening = ~U[2027-06-12 19:00:00Z]

    assert DatePoll.openable([@saturday, saturday_evening], @deadline, @now) == :ok
  end

  # A poll holds 2 to 25 date options, all distinct and still ahead, and
  # closes by itself before the earliest of them, so every option is still
  # ahead when it closes. What breaks a rule is named: the options as a
  # whole, the option at its place in the order stated, or the deadline.
  for {label, starts, deadline, broken} <- [
        {"a single date option", [@saturday], @deadline, :options},
        {"26 date options", for(minute <- 0..25, do: DateTime.add(@saturday, minute, :minute)),
         @deadline, :options},
        {"a date option before the current instant", [@saturday, ~U[2026-12-06 11:59:59Z]],
         ~U[2026-12-06 11:00:00Z], {:option, 1}},
        {"a date option that repeats an earlier one", [@saturday, @sunday, @saturday], @deadline,
         {:option, 2}},
        {"a deadline before the current instant", [@saturday, @sunday], ~U[2026-12-06 11:59:59Z],
         :deadline},
        {"a deadline at the earliest date option", [@sunday, @saturday], @saturday, :deadline},
        {"a deadline after the earliest date option", [@saturday, @sunday],
         ~U[2027-06-12 18:00:00Z], :deadline}
      ] do
    test "refuses #{label}, naming what breaks the rule" do
      {:error, {broken, _message}} =
        DatePoll.openable(unquote(Macro.escape(starts)), unquote(Macro.escape(deadline)), @now)

      assert broken == unquote(Macro.escape(broken))
    end
  end
end
