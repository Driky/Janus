defmodule Bot.Discord.Infrastructure.StatusCardEditsTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Infrastructure.StatusCardEdits

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @window 2_000
  @timeout 15_000

  test "redraws a card at once when it is marked after a quiet spell" do
    {edits, _clock} = start_edits()

    StatusCardEdits.mark(edits, @event_id)

    assert_receive {:redraw, @event_id, nil, _redraw}
  end

  # Starts the status card edits with a clock the test sets (see
  # `set_clock/2`), from 0, and timers it fires itself: every timer the
  # edits set is sent to the test as `{:timer, destination, message,
  # delay}`. Each redraw tells the test it started, as `{:redraw,
  # event_id, sent_card, redraw}`, and ends with what the test sends
  # `redraw` as `{:end_redraw, result}`. Gives the edits and the clock.
  defp start_edits(options \\ []) do
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)
    clock = :atomics.new(1, signed: true)

    defaults = [
      task_supervisor: task_supervisor,
      window: @window,
      max_per_second: 10,
      timeout: @timeout,
      redraw: fn event_id, sent_card ->
        send(test_pid, {:redraw, event_id, sent_card, self()})

        receive do
          {:end_redraw, result} -> result
        end
      end,
      clock: fn -> :atomics.get(clock, 1) end,
      send_after: fn destination, message, delay ->
        send(test_pid, {:timer, destination, message, delay})
        make_ref()
      end
    ]

    {start_supervised!({StatusCardEdits, Keyword.merge(defaults, options)}), clock}
  end
end
