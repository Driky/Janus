defmodule Bot.Discord.Infrastructure.StatusCardEditsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.StatusCardEdits

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @window 2_000
  @timeout 15_000

  test "redraws a card at once when it is marked after a quiet spell" do
    {edits, _time} = start_edits()

    StatusCardEdits.mark(edits, @event_id)

    assert_receive {:redraw, @event_id, nil, _redraw}
  end

  # Leading edge, then at most one redraw a window: a card that keeps
  # changing is still redrawn every window, which a debounce would not.
  test "collapses the changes marked within the window into one redraw, one window after the previous one started" do
    marked_at = 500
    just_before_window = @window - 1
    {edits, time} = start_edits()

    StatusCardEdits.mark(edits, @event_id)
    assert_receive {:redraw, @event_id, nil, first}
    end_redraw(edits, first, {:ok, nil})
    advance(time, edits, marked_at)
    StatusCardEdits.mark(edits, @event_id)
    StatusCardEdits.mark(edits, @event_id)
    advance(time, edits, just_before_window)
    refute_received {:redraw, _event_id, _sent_card, _redraw}
    advance(time, edits, @window)

    assert_receive {:redraw, @event_id, nil, _redraw}
    refute_received {:redraw, _event_id, _sent_card, _redraw}
  end

  # A redraw slowed by Discord's rate limits can outlast the window: the
  # card never has two in flight, and the next one starts once it ends.
  test "redraws a change marked while a redraw of the card is in flight once that redraw ends" do
    past_window = @window + 1_000
    {edits, time} = start_edits()

    StatusCardEdits.mark(edits, @event_id)
    assert_receive {:redraw, @event_id, nil, in_flight}
    advance(time, edits, past_window)
    StatusCardEdits.mark(edits, @event_id)
    _state = :sys.get_state(edits)
    refute_received {:redraw, _event_id, _sent_card, _redraw}
    end_redraw(edits, in_flight, {:ok, nil})

    assert_receive {:redraw, @event_id, nil, _redraw}
  end

  # So a redraw that would send the same card skips the edit: the outbox
  # delivering a domain event twice, or a change the card does not show.
  test "hands the next redraw of a card the status card the previous one sent" do
    marked_at = 500
    sent_card = {"1578694137836750001", %{title: "Picnic by the lake"}}
    {edits, time} = start_edits()

    StatusCardEdits.mark(edits, @event_id)
    assert_receive {:redraw, @event_id, nil, first}
    end_redraw(edits, first, {:ok, sent_card})
    advance(time, edits, marked_at)
    StatusCardEdits.mark(edits, @event_id)
    advance(time, edits, @window)

    assert_receive {:redraw, @event_id, ^sent_card, _redraw}
  end

  # The edits keep only the cards that are busy, however many events the
  # bot has drawn.
  test "forgets the status card a redraw sent once the card's window passed with no change waiting" do
    sent_card = {"1578694137836750001", %{title: "Picnic by the lake"}}
    {edits, time} = start_edits()

    StatusCardEdits.mark(edits, @event_id)
    assert_receive {:redraw, @event_id, nil, first}
    end_redraw(edits, first, {:ok, sent_card})
    advance(time, edits, @window)
    StatusCardEdits.mark(edits, @event_id)

    assert_receive {:redraw, @event_id, nil, _redraw}
  end

  # Many busy cards stay far from Discord's 50 requests per second for
  # the whole bot: the cards waiting for a slot go out oldest change
  # first, each when the oldest redraw of the last second is a second old.
  test "starts at most the cap of redraws in a second across cards, the oldest change first" do
    cap = 1
    second = 1_000
    older_marked_at = 10
    later_marked_at = 20
    later_event_id = "0193f1a2-7b3c-7def-8123-00000000000b"
    older_event_id = "0193f1a2-7b3c-7def-8123-00000000000c"
    {edits, time} = start_edits(max_per_second: cap)

    StatusCardEdits.mark(edits, @event_id)
    assert_receive {:redraw, @event_id, nil, _redraw}
    advance(time, edits, older_marked_at)
    StatusCardEdits.mark(edits, older_event_id)
    advance(time, edits, later_marked_at)
    StatusCardEdits.mark(edits, later_event_id)
    advance(time, edits, second - 1)
    refute_received {:redraw, _event_id, _sent_card, _redraw}
    advance(time, edits, second)
    assert_receive {:redraw, ^older_event_id, nil, _redraw}
    refute_received {:redraw, _event_id, _sent_card, _redraw}
    advance(time, edits, 2 * second)

    assert_receive {:redraw, ^later_event_id, nil, _redraw}
  end

  # A run that failed may have edited the card before it stopped, so the
  # card the post shows is no longer known: the next redraw edits it.
  test "hands the redraw after a failed one no status card" do
    sent_card = {"1578694137836750001", %{title: "Picnic by the lake"}}
    marked_at = 500
    marked_again_at = @window + marked_at
    {edits, time} = start_edits()

    capture_log(fn ->
      StatusCardEdits.mark(edits, @event_id)
      assert_receive {:redraw, @event_id, nil, first}
      end_redraw(edits, first, {:ok, sent_card})
      advance(time, edits, marked_at)
      StatusCardEdits.mark(edits, @event_id)
      advance(time, edits, @window)
      assert_receive {:redraw, @event_id, ^sent_card, failing}
      end_redraw(edits, failing, {:error, {:edit_status_card, :unavailable}})
      advance(time, edits, marked_again_at)
      StatusCardEdits.mark(edits, @event_id)
      advance(time, edits, 2 * @window)
    end)

    assert_receive {:redraw, @event_id, nil, _redraw}
  end

  # Nothing waits on a redraw's result: the log is where a failed one
  # shows, with what fixes it.
  test "logs a redraw that failed as an error, saying why and that the next change to the roster or the organizer's Refresh redraws it" do
    failure = {:tag_missing, "Gauging interest"}

    expected_line =
      "[error] Redrawing the forum post of event #{@event_id} after a change to its roster " <>
        "failed: the forum has no Gauging interest tag (someone renamed or deleted it): run " <>
        "/setup again, which puts the tags back. The next change to the event's roster, or " <>
        "the organizer's Refresh on the setup card, redraws it."

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        StatusCardEdits.mark(edits, @event_id)
        assert_receive {:redraw, @event_id, nil, redraw}
        end_redraw(edits, redraw, {:error, failure})
      end)

    assert log =~ expected_line
  end

  test "emits a telemetry event for each redraw that failed, naming the event" do
    event_id = "0193f1a2-7b3c-7def-8123-00000000000e"
    telemetry_event = StatusCardEdits.failure_telemetry_event()
    expected_metadata = %{event_id: event_id}
    {edits, _time} = start_edits()
    attach_telemetry(telemetry_event)

    capture_log(fn ->
      StatusCardEdits.mark(edits, event_id)
      assert_receive {:redraw, ^event_id, nil, redraw}
      end_redraw(edits, redraw, {:error, {:tag_missing, "Gauging interest"}})
    end)

    assert_receive {:telemetry, ^telemetry_event, %{count: 1}, ^expected_metadata}
  end

  # A crash's message and its stack frames' arguments can hold an
  # event's details or a Discord response: only its shape is logged.
  test "logs a redraw that crashed as an error, without its message or the arguments of its stack frames" do
    secret = "Picnic by the lake"

    expected_start =
      "[error] Redrawing the forum post of event #{@event_id} after a change to its roster " <>
        "failed: it crashed. The next change to the event's roster, or the organizer's " <>
        "Refresh on the setup card, redraws it.\n** (ArgumentError)"

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        StatusCardEdits.mark(edits, @event_id)
        assert_receive {:redraw, @event_id, nil, redraw}
        finish_redraw(edits, redraw, fn -> raise ArgumentError, secret end)
      end)

    assert {log =~ expected_start, log =~ secret} == {true, false}
  end

  # The run's deadline is the handler timeout from its start: one that
  # runs past it is stopped, as the stream stops a handler.
  test "stops a redraw that runs past the timeout, logging that it did not finish in time" do
    expected_line =
      "[error] Redrawing the forum post of event #{@event_id} after a change to its roster " <>
        "failed: it did not finish within #{@timeout} ms. The next change to the event's " <>
        "roster, or the organizer's Refresh on the setup card, redraws it."

    {edits, time} = start_edits()

    log =
      capture_log(fn ->
        StatusCardEdits.mark(edits, @event_id)
        assert_receive {:redraw, @event_id, nil, redraw}
        monitor = Process.monitor(redraw)
        advance(time, edits, @timeout)
        assert_receive {:DOWN, ^monitor, :process, ^redraw, :killed}
      end)

    assert log =~ expected_line
  end

  # An exit signal no catch sees, as when the task supervisor the
  # redraws run under restarts: the edits log it and stay up.
  test "logs a redraw taken down by an exit signal as an error, by the shape of its reason" do
    expected_line =
      "[error] Redrawing the forum post of event #{@event_id} after a change to its roster " <>
        "failed: it exited: :killed. The next change to the event's roster, or the " <>
        "organizer's Refresh on the setup card, redraws it."

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        StatusCardEdits.mark(edits, @event_id)
        assert_receive {:redraw, @event_id, nil, redraw}
        monitor = Process.monitor(redraw)
        Process.exit(redraw, :kill)
        assert_receive {:DOWN, ^monitor, :process, ^redraw, :killed}
        _state = :sys.get_state(edits)
      end)

    assert log =~ expected_line
  end

  test "names the telemetry event of a failed redraw" do
    assert StatusCardEdits.failure_telemetry_event() == [:bot, :status_card, :redraw, :failure]
  end

  # Starts the status card edits with a time the test moves on itself (see
  # `advance/3`), from 0: a clock, and timers that fire when the test
  # moves the clock past them. Each redraw tells the test it started, as
  # `{:redraw, event_id, sent_card, redraw}`, and ends when the test ends
  # it (see `end_redraw/3` and `finish_redraw/3`). Gives the edits and the time.
  defp start_edits(options \\ []) do
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)
    time = start_supervised!({Agent, fn -> %{now: 0, timers: []} end})

    defaults = [
      task_supervisor: task_supervisor,
      window: @window,
      max_per_second: 10,
      timeout: @timeout,
      redraw: fn event_id, sent_card ->
        send(test_pid, {:redraw, event_id, sent_card, self()})

        receive do
          {:end_redraw, ending} -> ending.()
        end
      end,
      clock: fn -> Agent.get(time, & &1.now) end,
      send_after: fn destination, message, delay ->
        Agent.update(time, fn %{now: now, timers: timers} = state ->
          %{state | timers: [{now + delay, destination, message} | timers]}
        end)

        make_ref()
      end
    ]

    {start_supervised!({StatusCardEdits, Keyword.merge(defaults, options)}), time}
  end

  # Moves the clock to `now`, fires the timers due by then, oldest first,
  # with those they set in turn, and waits for `edits` to handle them.
  defp advance(time, edits, now) do
    due =
      Agent.get_and_update(time, fn %{timers: timers} ->
        {due, later} = Enum.split_with(timers, fn {at, _destination, _message} -> at <= now end)
        {Enum.sort_by(due, &elem(&1, 0)), %{now: now, timers: later}}
      end)

    for {_at, destination, message} <- due, do: send(destination, message)
    _state = :sys.get_state(edits)

    if due != [], do: advance(time, edits, now)
  end

  # Ends the redraw `redraw` with `result`, and waits for `edits` to
  # handle its end.
  defp end_redraw(edits, redraw, result), do: finish_redraw(edits, redraw, fn -> result end)

  # Ends the redraw `redraw` by running `ending` in it, and waits for
  # `edits` to handle its end.
  defp finish_redraw(edits, redraw, ending) do
    monitor = Process.monitor(redraw)
    send(redraw, {:end_redraw, ending})
    assert_receive {:DOWN, ^monitor, :process, ^redraw, _reason}
    _state = :sys.get_state(edits)
  end

  # Sends the test every `telemetry_event` emitted while it runs.
  defp attach_telemetry(telemetry_event) do
    handler_id = make_ref()
    test_process = self()

    :ok =
      :telemetry.attach(
        handler_id,
        telemetry_event,
        fn name, measurements, metadata, _config ->
          send(test_process, {:telemetry, name, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
