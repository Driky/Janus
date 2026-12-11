defmodule Bot.Discord.Infrastructure.StatusCardEditsSupervisorTest do
  # Not async: the status card edits and their task supervisor run under
  # fixed names.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Bot.Discord.Infrastructure.StatusCardEditsSupervisor

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # How long the test waits for a process to go down: generous, so a
  # loaded machine does not fail a test that only waits.
  @down_wait 2_000

  # The restarted edits know of no redraw in flight: one left running
  # could edit a card at the same time as the next.
  test "stops the redraws in flight when the status card edits crash" do
    test_pid = self()

    redraw = fn event_id, _missing_post ->
      send(test_pid, {:redraw, event_id, self()})

      receive do
        :never -> :ok
      end
    end

    start_supervised!(
      {StatusCardEditsSupervisor,
       window: 2_000,
       requests_per_second: 10,
       timeout: 15_000,
       discord_server_retention: 3_600_000,
       redraw: redraw}
    )

    StatusCardEdits.mark(@event_id)
    assert_receive {:redraw, @event_id, in_flight}
    monitor = Process.monitor(in_flight)
    Process.exit(Process.whereis(StatusCardEdits), :kill)

    assert_receive {:DOWN, ^monitor, :process, ^in_flight, _reason}, @down_wait
  end
end
