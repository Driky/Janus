defmodule Server.EventPlanning.Domain.DatePollBumpTest do
  use ExUnit.Case, async: true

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
