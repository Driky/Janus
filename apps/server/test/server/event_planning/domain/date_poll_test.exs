defmodule Server.EventPlanning.Domain.DatePollTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.DateOption
  alias Server.EventPlanning.Domain.DateOptionId
  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Domain.EventDuration
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.TimeZone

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

  # A poll is open from the moment it is opened, and lists its date
  # options earliest start first, whatever order their organizer typed
  # them in, each keeping the ID it was given.
  test "opens a poll, open, with its date options earliest start first" do
    poll_id = DatePollId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a01")
    event_id = EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
    sunday_option = option("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a03", @sunday)
    saturday_option = option("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a02", @saturday)
    duration = EventDuration.new!(180)
    time_zone = TimeZone.new!("Europe/Paris")

    expected = %DatePoll{
      id: poll_id,
      event_id: event_id,
      status: :open,
      closed_reason: nil,
      opened_at: @now,
      deadline_at: @deadline,
      duration: duration,
      time_zone: time_zone,
      bump_every_day: true,
      chosen_option_id: nil,
      options: [saturday_option, sunday_option]
    }

    opened =
      DatePoll.open(
        %{
          id: poll_id,
          event_id: event_id,
          options: [sunday_option, saturday_option],
          duration: duration,
          time_zone: time_zone,
          deadline_at: @deadline,
          bump_every_day: true
        },
        @now
      )

    assert opened == {:ok, expected}
  end

  defp option(id, starts_at),
    do: %DateOption{id: DateOptionId.new!(id), starts_at: starts_at}
end
