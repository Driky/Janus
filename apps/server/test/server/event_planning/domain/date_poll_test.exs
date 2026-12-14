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
end
