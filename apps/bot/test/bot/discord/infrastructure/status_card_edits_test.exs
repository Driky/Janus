defmodule Bot.Discord.Infrastructure.StatusCardEditsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.StatusCardEdits

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @window 2_000
  @timeout 15_000
  @discord_server_retention 3_600_000

  # The events of eleven busy cards, in the order the tests mark them.
  @busy_event_ids [
    "0193f1a2-7b3c-7def-8123-000000000001",
    "0193f1a2-7b3c-7def-8123-000000000002",
    "0193f1a2-7b3c-7def-8123-000000000003",
    "0193f1a2-7b3c-7def-8123-000000000004",
    "0193f1a2-7b3c-7def-8123-000000000005",
    "0193f1a2-7b3c-7def-8123-000000000006",
    "0193f1a2-7b3c-7def-8123-000000000007",
    "0193f1a2-7b3c-7def-8123-000000000008",
    "0193f1a2-7b3c-7def-8123-000000000009",
    "0193f1a2-7b3c-7def-8123-000000000010",
    "0193f1a2-7b3c-7def-8123-000000000011"
  ]

  # What a redraw of one request, the card's edit, reports, for an event
  # whose Discord server it did not learn.
  @one_request %{requests: 1, discord_server_id: nil}

  # The lines the edits log: a redraw that failed, or a message they did
  # not expect.
  @edits_lines ~r/Redrawing the status card of event|status card edits/

  test "redraws a card at once when it is marked after a quiet spell" do
    {edits, _time} = start_edits()

    mark(edits, @event_id)

    assert_receive {:redraw, @event_id, _redraw}
  end

  # Leading edge, then at most one redraw a window: a card that keeps
  # changing is still redrawn every window, which a debounce would not.
  test "collapses the changes marked within the window into one redraw, one window after the previous one started" do
    marked_at = 500
    just_before_window = @window - 1
    {edits, time} = start_edits()

    mark(edits, @event_id)
    assert_receive {:redraw, @event_id, first}
    end_redraw(edits, first, {:ok, @one_request})
    advance(time, edits, marked_at)
    mark(edits, @event_id)
    mark(edits, @event_id)
    advance(time, edits, just_before_window)
    before_window = started()
    advance(time, edits, @window)

    assert {before_window, started()} == {[@event_id], [@event_id]}
  end

  # A change to the place leaves an event with no post recorded to
  # publishing's handler, but a change to the roster draws its post, the
  # repair of a drawing that failed: one redraw for both must still draw
  # it, whichever was marked last.
  for {label, first_marking, second_marking} <- [
        {"its roster, then its place", :mark, :mark_place},
        {"its place, then its roster", :mark_place, :mark}
      ] do
    test "draws the missing post of a card marked for #{label} within one window" do
      marked_at = 500
      test_pid = self()

      redraw = fn event_id, missing_post ->
        send(test_pid, {:redraw, event_id, self()})
        send(test_pid, {:missing_post, missing_post})

        receive do
          {:end_redraw, ending} -> ending.()
        end
      end

      {edits, time} = start_edits(redraw: redraw)

      mark(edits, @event_id)
      assert_receive {:redraw, @event_id, first}
      assert_receive {:missing_post, :draw}
      end_redraw(edits, first, {:ok, @one_request})
      advance(time, edits, marked_at)

      apply(StatusCardEdits, unquote(first_marking), [edits, @event_id])
      apply(StatusCardEdits, unquote(second_marking), [edits, @event_id])
      _state = :sys.get_state(edits)

      advance(time, edits, @window)

      assert_receive {:redraw, @event_id, _second}
      assert_receive {:missing_post, :draw}
    end
  end

  # A redraw slowed by Discord's rate limits can outlast the window: the
  # card never has two in flight, and the next one starts once it ends,
  # whichever way it ends.
  for ending <- [:returned_ok, :returned_error, :raised, :timed_out, :killed] do
    test "redraws a change marked while a redraw of the card is in flight once that redraw ends: #{ending}" do
      past_window = @window + 1_000
      {edits, time} = start_edits()

      {while_in_flight, _log} =
        with_log(fn ->
          mark(edits, @event_id)
          assert_receive {:redraw, @event_id, in_flight}
          advance(time, edits, past_window)
          mark(edits, @event_id)
          while_in_flight = started()
          end_by(unquote(ending), edits, time, in_flight)
          while_in_flight
        end)

      assert {while_in_flight, started()} == {[@event_id], [@event_id]}
    end
  end

  # The edits keep only the cards that are busy, however many events the
  # bot has drawn.
  test "forgets a card once its window passed with no change waiting" do
    {edits, time} = start_edits()

    mark(edits, @event_id)
    assert_receive {:redraw, @event_id, first}
    end_redraw(edits, first, {:ok, @one_request})
    advance(time, edits, @window)

    assert :sys.get_state(edits).cards == %{}
  end

  # Many busy cards keep their edits, one request per redraw, within the
  # budget for the whole bot: the cards of one Discord server (here all
  # unknown) waiting for room go out oldest change first, each when the
  # oldest request charged in the last second is a second old.
  test "starts at most the budget of one-request redraws in a second across cards, the oldest change first" do
    budget = 1
    second = 1_000
    older_marked_at = 10
    later_marked_at = 20
    later_event_id = "0193f1a2-7b3c-7def-8123-00000000000b"
    older_event_id = "0193f1a2-7b3c-7def-8123-00000000000c"
    {edits, time} = start_edits(requests_per_second: budget)

    mark(edits, @event_id)
    advance(time, edits, older_marked_at)
    mark(edits, older_event_id)
    advance(time, edits, later_marked_at)
    mark(edits, later_event_id)
    advance(time, edits, second - 1)
    within_first_second = started()
    advance(time, edits, second)
    at_one_second = started()
    advance(time, edits, 2 * second)

    assert {within_first_second, at_one_second, started()} ==
             {[@event_id], [older_event_id], [later_event_id]}
  end

  # A redraw is charged one request as it starts; one that made more (a
  # closed post reopened, a whole post drawn) has the rest charged as it
  # ends, so the next starts wait for them to leave the second.
  test "charges the requests a redraw made beyond its first as it ends, the next card waiting for them" do
    budget = 2
    ended_at = 500
    other_marked_at = 600
    second = 1_000
    reopened = %{@one_request | requests: 3}
    other_event_id = "0193f1a2-7b3c-7def-8123-00000000000b"
    {edits, time} = start_edits(requests_per_second: budget)

    mark(edits, @event_id)
    assert_receive {:redraw, @event_id, redraw}
    advance(time, edits, ended_at)
    end_redraw(edits, redraw, {:ok, reopened})
    advance(time, edits, other_marked_at)
    mark(edits, other_event_id)
    advance(time, edits, ended_at + second - 1)
    while_charged = started()
    advance(time, edits, ended_at + second)

    assert {while_charged, started()} == {[@event_id], [other_event_id]}
  end

  # Redraws waiting on a route Nostrum slows stay in flight without
  # holding back other cards: only the budget limits the starts, and the
  # timeout ends a stuck one.
  test "starts every card the budget has room for, however many redraws are in flight" do
    budget = length(@busy_event_ids)
    {edits, _time} = start_edits(requests_per_second: budget)

    mark_all(edits, @busy_event_ids)

    assert started() == @busy_event_ids
  end

  # One Discord server's burst must not hold back another's cards: when
  # the budget is short, the Discord servers with a card due take turns,
  # each starting its oldest change. A card's Discord server is known from
  # its last redraw, and kept once the card goes quiet.
  test "takes turns across Discord servers when the budget is short, the oldest change first within each" do
    budget = 1
    second = 1_000
    marked_again_at = 4_000
    first_server = "1100000000000000001"
    other_server = "1100000000000000002"
    first_event_id = "0193f1a2-7b3c-7def-8123-00000000000a"
    second_event_id = "0193f1a2-7b3c-7def-8123-00000000000b"
    other_event_id = "0193f1a2-7b3c-7def-8123-00000000000c"
    {edits, time} = start_edits(requests_per_second: budget)

    redraw_once(edits, first_event_id, first_server)
    advance(time, edits, second)
    redraw_once(edits, second_event_id, first_server)
    advance(time, edits, 2 * second)
    redraw_once(edits, other_event_id, other_server)
    advance(time, edits, marked_again_at)
    _earlier = started()
    mark(edits, first_event_id)
    advance(time, edits, marked_again_at + 1)
    mark(edits, second_event_id)
    advance(time, edits, marked_again_at + 2)
    mark(edits, other_event_id)
    advance(time, edits, marked_again_at + second)

    assert started() == [first_event_id, other_event_id]
  end

  # A card whose Discord server the edits do not know yet (its first
  # redraw since the bot started) waits in a lane of its own, which takes
  # its turn as one Discord server does: a burst of cards new to the bot
  # shares it for their first redraw.
  test "gives the cards of unknown Discord servers one turn among the Discord servers" do
    budget = 1
    second = 1_000
    marked_again_at = 3_000
    known_server = "1100000000000000001"
    known_event_id = "0193f1a2-7b3c-7def-8123-00000000000a"
    other_known_event_id = "0193f1a2-7b3c-7def-8123-00000000000b"
    new_event_id = "0193f1a2-7b3c-7def-8123-00000000000c"
    other_new_event_id = "0193f1a2-7b3c-7def-8123-00000000000d"
    {edits, time} = start_edits(requests_per_second: budget)

    redraw_once(edits, known_event_id, known_server)
    advance(time, edits, second)
    redraw_once(edits, other_known_event_id, known_server)
    advance(time, edits, marked_again_at)
    _earlier = started()

    mark(edits, new_event_id)
    advance(time, edits, marked_again_at + 1)
    mark(edits, other_new_event_id)
    advance(time, edits, marked_again_at + 2)
    mark(edits, known_event_id)
    advance(time, edits, marked_again_at + 3)
    mark(edits, other_known_event_id)

    first_turn = started()
    advance(time, edits, marked_again_at + second)
    second_turn = started()
    advance(time, edits, marked_again_at + 2 * second)

    assert {first_turn, second_turn, started()} ==
             {[new_event_id], [known_event_id], [other_new_event_id]}
  end

  # The edits keep an event's Discord server only while its card changes
  # now and then: past the retention with no change it is forgotten, and
  # the card waits with those of unknown Discord servers until its next
  # redraw reports it again.
  test "forgets an event's Discord server once the retention passed with no change to its card" do
    budget = 1
    second = 1_000
    retention = 5_000
    marked_again_at = 5_500
    known_server = "1100000000000000001"
    stale_event_id = "0193f1a2-7b3c-7def-8123-00000000000a"
    kept_event_id = "0193f1a2-7b3c-7def-8123-00000000000b"
    new_event_id = "0193f1a2-7b3c-7def-8123-00000000000c"

    {edits, time} =
      start_edits(requests_per_second: budget, discord_server_retention: retention)

    redraw_once(edits, stale_event_id, known_server)
    advance(time, edits, second)
    redraw_once(edits, kept_event_id, known_server)
    advance(time, edits, marked_again_at)
    _earlier = started()
    mark(edits, new_event_id)
    advance(time, edits, marked_again_at + 1)
    mark(edits, stale_event_id)
    advance(time, edits, marked_again_at + 2)
    mark(edits, kept_event_id)
    advance(time, edits, marked_again_at + second)

    assert started() == [new_event_id, kept_event_id]
  end

  # A wake set for later is replaced when something falls due sooner, and
  # its message still comes: it starts nothing before its card's window.
  test "ignores a wake it no longer waits for" do
    marked_at = 500
    {edits, time} = start_edits()

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, first}
        end_redraw(edits, first, {:ok, @one_request})
        advance(time, edits, marked_at)
        mark(edits, @event_id)
        send(edits, {:wake, make_ref()})
        _state = :sys.get_state(edits)
      end)

    assert {log =~ @edits_lines, started()} == {false, [@event_id]}
  end

  # The timeout set when a redraw started is not cancelled when it ends
  # in time: its message comes later and stops nothing.
  test "ignores the timeout of a redraw that ended in time" do
    {edits, time} = start_edits()

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
        end_redraw(edits, redraw, {:ok, @one_request})
        advance(time, edits, @timeout)
      end)

    refute log =~ @edits_lines
  end

  # A redraw stopped for its timeout may have sent its result just before
  # it was killed: the result comes after its failure was logged.
  test "ignores the result of a redraw it no longer waits for" do
    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        send(edits, {make_ref(), :ok})
        _state = :sys.get_state(edits)
      end)

    refute log =~ @edits_lines
  end

  # The budget counts the requests charged across cards, however many it
  # allows.
  test "starts exactly the budget of one-request redraws in a second, the next card waiting for the second to pass" do
    budget = 3
    second = 1_000
    event_ids = Enum.take(@busy_event_ids, budget + 1)
    {edits, time} = start_edits(requests_per_second: budget)

    mark_all(edits, event_ids)
    within_the_second = started()
    advance(time, edits, second)

    assert {within_the_second, started()} ==
             {Enum.take(event_ids, budget), [List.last(event_ids)]}
  end

  # A message from no part of the edits must not take them down, with
  # every change they wait to redraw.
  test "logs a message it does not expect as a warning, by its shape, and goes on" do
    unexpected = {:unexpected, "Picnic by the lake"}

    expected_line =
      "[warning] The status card edits got a message they do not expect: {:unexpected, a binary}"

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        send(edits, unexpected)
        mark(edits, @event_id)
      end)

    assert {log =~ expected_line, started()} == {true, [@event_id]}
  end

  # A redraw gives `:ok` or `{:error, failure}`; anything else is a bug
  # in it, logged by its shape and counted, never a crash of the edits.
  test "logs a redraw that returned anything else as failed, by the shape of what it returned" do
    returned = {:drawn, "Picnic by the lake"}
    telemetry_event = StatusCardEdits.failure_telemetry_event()
    expected_metadata = %{event_id: @event_id}

    expected_line =
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: it returned {:drawn, a binary}. The next change to the event's " <>
        "roster or place, or the organizer's Refresh of its setup card while they still have it, redraws it."

    {edits, _time} = start_edits()
    attach_telemetry(edits, telemetry_event)

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
        end_redraw(edits, redraw, returned)
      end)

    assert log =~ expected_line
    assert_receive {:telemetry, ^telemetry_event, %{count: 1}, ^expected_metadata}
  end

  # Drawing a post fails only with the failures it describes; another
  # one is a bug in it, logged by its shape and counted, never a crash of
  # the edits.
  test "logs a redraw that failed with a failure it cannot describe, by the shape of what it returned" do
    returned = {:error, "Picnic by the lake"}
    spent = @one_request
    telemetry_event = StatusCardEdits.failure_telemetry_event()
    expected_metadata = %{event_id: @event_id}

    expected_line =
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: it returned {:error, a binary}. The next change to the event's " <>
        "roster or place, or the organizer's Refresh of its setup card while they still have it, redraws it."

    {edits, _time} = start_edits()
    attach_telemetry(edits, telemetry_event)

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
        end_redraw(edits, redraw, {returned, spent})
      end)

    assert log =~ expected_line
    assert_receive {:telemetry, ^telemetry_event, %{count: 1}, ^expected_metadata}
  end

  # The task supervisor the redraws run under may be down for a moment
  # (restarting): the redraw cannot start, which is a failed redraw, not a
  # crash of the edits.
  test "logs a redraw it could not start as failed, and goes on" do
    expected_line =
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: it could not start: :noproc. The next change to the event's " <>
        "roster or place, or the organizer's Refresh of its setup card while they still have it, redraws it."

    {edits, _time} = start_edits(task_supervisor: :no_task_supervisor_runs_here)

    log = capture_log(fn -> mark(edits, @event_id) end)

    assert log =~ expected_line
  end

  # Nothing waits on a redraw's result: the log is where a failed one
  # shows, with what fixes it.
  test "logs a redraw that failed as an error, saying why and that the next change to the roster or the organizer's Refresh redraws it" do
    failure = {:tag_missing, "Gauging interest"}

    expected_line =
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: the forum has no Gauging interest tag (someone renamed or deleted " <>
        "it): run /setup again, which puts the tags back. The next change to the event's " <>
        "roster or place, or the organizer's Refresh of its setup card while they still have it, " <>
        "redraws it."

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
        end_redraw(edits, redraw, {{:error, failure}, @one_request})
      end)

    assert log =~ expected_line
  end

  test "emits a telemetry event for each redraw that failed, naming the event" do
    event_id = "0193f1a2-7b3c-7def-8123-00000000000e"
    telemetry_event = StatusCardEdits.failure_telemetry_event()
    expected_metadata = %{event_id: event_id}
    {edits, _time} = start_edits()
    attach_telemetry(edits, telemetry_event)

    capture_log(fn ->
      mark(edits, event_id)
      assert_receive {:redraw, ^event_id, redraw}
      end_redraw(edits, redraw, {{:error, {:tag_missing, "Gauging interest"}}, @one_request})
    end)

    assert_receive {:telemetry, ^telemetry_event, %{count: 1}, ^expected_metadata}
  end

  # A crash's message and its stack frames' arguments can hold an
  # event's details or a Discord response: only its shape is logged.
  test "logs a redraw that crashed as an error, without its message or the arguments of its stack frames" do
    secret = "Picnic by the lake"

    expected_start =
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: it crashed. The next change to the event's roster or place, or the " <>
        "organizer's Refresh of its setup card while they still have it, redraws it.\n** (ArgumentError)"

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
        finish_redraw(edits, redraw, fn -> raise ArgumentError, secret end)
      end)

    assert {log =~ expected_start, log =~ secret} == {true, false}
  end

  # The run's deadline is the handler timeout from its start: one that
  # runs past it is stopped, as the stream stops a handler.
  test "stops a redraw that runs past the timeout, logging that it did not finish in time" do
    expected_line =
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: it did not finish within #{@timeout} ms. The next change to the " <>
        "event's roster or place, or the organizer's Refresh of its setup card while they still have it, redraws it."

    {edits, time} = start_edits()

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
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
      "[error] Redrawing the status card of event #{@event_id} after a change to its " <>
        "roster or place failed: it exited: :killed. The next change to the event's roster or place, or the " <>
        "organizer's Refresh of its setup card while they still have it, redraws it."

    {edits, _time} = start_edits()

    log =
      capture_log(fn ->
        mark(edits, @event_id)
        assert_receive {:redraw, @event_id, redraw}
        monitor = Process.monitor(redraw)
        Process.exit(redraw, :kill)
        assert_receive {:DOWN, ^monitor, :process, ^redraw, :killed}
        _state = :sys.get_state(edits)
      end)

    assert log =~ expected_line
  end

  # A missing setting fails the bot's start, not the first redraw.
  for required <- [
        :task_supervisor,
        :window,
        :requests_per_second,
        :timeout,
        :discord_server_retention
      ] do
    test "refuses to start without #{inspect(required)}" do
      options = [
        task_supervisor: start_supervised!(Task.Supervisor),
        window: @window,
        requests_per_second: 10,
        timeout: @timeout,
        discord_server_retention: @discord_server_retention
      ]

      assert {:error, _reason} =
               start_supervised({StatusCardEdits, Keyword.delete(options, unquote(required))})
    end
  end

  # Between a crash of the edits and their restart, a change has nowhere
  # to go: the log says so rather than drop it silently.
  test "logs a warning naming the event when a change is marked while the edits are not running" do
    expected_line =
      "[warning] The status card edits are not running, so the status card of event " <>
        "#{@event_id} is not redrawn after this change to its roster or place: the next change to " <>
        "the event's roster or place, or the organizer's Refresh of its setup card while they still " <>
        "have it, redraws it."

    log = capture_log(fn -> StatusCardEdits.mark(:no_status_card_edits_here, @event_id) end)

    assert log =~ expected_line
  end

  # How far a card falls behind its changes shows when the budget is
  # short: the lag runs from the change first marked since the card's
  # last redraw started to the start of the next.
  test "emits a telemetry event when a redraw starts, with how long its change waited" do
    marked_at = 500
    expected_lag = @window - marked_at
    expected_metadata = %{event_id: @event_id, discord_server_id: nil}
    {edits, time} = start_edits()

    mark(edits, @event_id)
    assert_receive {:redraw, @event_id, first}
    end_redraw(edits, first, {:ok, @one_request})
    advance(time, edits, marked_at)
    mark(edits, @event_id)
    _first_start = started()
    advance(time, edits, @window)

    assert_received {:started, %{lag: ^expected_lag}, ^expected_metadata}
  end

  # The lag of one Discord server's cards tells whether the turns keep
  # each its fair share.
  test "names in the start telemetry the card's Discord server, once a redraw reported it" do
    marked_at = 500
    discord_server_id = "1100000000000000001"
    expected_metadata = %{event_id: @event_id, discord_server_id: discord_server_id}
    {edits, time} = start_edits()

    redraw_once(edits, @event_id, discord_server_id)
    advance(time, edits, marked_at)
    mark(edits, @event_id)
    _first_start = started()
    advance(time, edits, @window)

    assert_received {:started, _measurements, ^expected_metadata}
  end

  test "names the telemetry event of a failed redraw" do
    assert StatusCardEdits.failure_telemetry_event() == [:bot, :status_card, :redraw, :failure]
  end

  # Starts the status card edits with a time the test moves on itself (see
  # `advance/3`), from 0: a clock, and timers that fire when the test
  # moves the clock past them. Each redraw tells the test it started, as
  # `{:redraw, event_id, redraw}`, and ends when the test ends
  # it (see `end_redraw/3` and `finish_redraw/3`); the test sees each
  # start as the edits make it (see `started/0`). Gives the edits and the
  # time.
  defp start_edits(options \\ []) do
    test_pid = self()
    task_supervisor = start_supervised!(Task.Supervisor)
    time = start_supervised!({Agent, fn -> %{now: 0, timers: []} end})

    defaults = [
      task_supervisor: task_supervisor,
      window: @window,
      requests_per_second: 10,
      timeout: @timeout,
      discord_server_retention: @discord_server_retention,
      redraw: fn event_id, _missing_post ->
        send(test_pid, {:redraw, event_id, self()})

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

    edits = start_supervised!({StatusCardEdits, Keyword.merge(defaults, options)})
    attach_starts(edits)
    {edits, time}
  end

  # Sends the test `{:started, measurements, metadata}` for each redraw
  # `edits` start, from their `:telemetry` event: emitted by the edits as
  # they start it, so before they handle their next message. The handler
  # runs in the process that emits, so the starts of the edits other tests
  # run are left out.
  defp attach_starts(edits) do
    handler_id = make_ref()
    test_process = self()

    :ok =
      :telemetry.attach(
        handler_id,
        StatusCardEdits.start_telemetry_event(),
        fn _name, measurements, metadata, _config ->
          if self() == edits, do: send(test_process, {:started, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  # The events of the redraws started since the test last asked, in the
  # order they started.
  defp started do
    receive do
      {:started, _measurements, %{event_id: event_id}} -> [event_id | started()]
    after
      0 -> []
    end
  end

  # Marks the cards of `event_ids` changed in `edits`, in that order.
  defp mark_all(edits, event_ids), do: Enum.each(event_ids, &mark(edits, &1))

  # Marks the card of `event_id` changed in `edits`, and ends the redraw
  # it starts as one request that read the event of `discord_server_id`.
  defp redraw_once(edits, event_id, discord_server_id) do
    mark(edits, event_id)
    assert_receive {:redraw, ^event_id, redraw}
    end_redraw(edits, redraw, {:ok, %{@one_request | discord_server_id: discord_server_id}})
  end

  # Marks the card of `event_id` changed in `edits`, and waits for them to
  # handle it, so the clock the test moves on next is not the mark's.
  defp mark(edits, event_id) do
    StatusCardEdits.mark(edits, event_id)
    _state = :sys.get_state(edits)
  end

  # Ends the redraw `redraw` in one of the ways a redraw ends, and waits
  # for `edits` to handle its end.
  defp end_by(:returned_ok, edits, _time, redraw),
    do: end_redraw(edits, redraw, {:ok, @one_request})

  defp end_by(:returned_error, edits, _time, redraw),
    do: end_redraw(edits, redraw, {{:error, {:tag_missing, "Gauging interest"}}, @one_request})

  defp end_by(:raised, edits, _time, redraw),
    do: finish_redraw(edits, redraw, fn -> raise ArgumentError end)

  defp end_by(:timed_out, edits, time, redraw) do
    monitor = Process.monitor(redraw)
    advance(time, edits, @timeout)
    assert_receive {:DOWN, ^monitor, :process, ^redraw, :killed}
  end

  defp end_by(:killed, edits, _time, redraw) do
    monitor = Process.monitor(redraw)
    Process.exit(redraw, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^redraw, :killed}
    _state = :sys.get_state(edits)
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

  # Sends the test every `telemetry_event` `edits` emit while it runs.
  # The handler runs in the process that emits, so the events of the
  # edits other tests run are left out.
  defp attach_telemetry(edits, telemetry_event) do
    handler_id = make_ref()
    test_process = self()

    :ok =
      :telemetry.attach(
        handler_id,
        telemetry_event,
        fn name, measurements, metadata, _config ->
          if self() == edits,
            do: send(test_process, {:telemetry, name, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
