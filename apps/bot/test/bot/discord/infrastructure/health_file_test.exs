defmodule Bot.Discord.Infrastructure.HealthFileTest do
  # Not async: the process checks the gateway on its own timer, possibly
  # before a test could allow it to use a private mock, so the mock is
  # global.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Infrastructure.HealthFile
  alias Nostrum.Struct.WSState

  setup :set_mox_global
  setup :verify_on_exit!

  # Long enough that the process never checks on its own during a test:
  # the tests send it the check message themselves.
  @no_timer_interval :timer.hours(1)

  @moduletag :tmp_dir

  # The file is backdated after the process starts, since starting removes
  # it: the check must refresh an existing file, not only create a missing
  # one. The session is on the same connection at both checks.
  test "refreshes the health file when the gateway is connected", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")
    an_hour_ago = System.os_time(:second) - 3600
    connection = :c.pid(0, 250, 0)

    stub(Bot.GatewaySessionsMock, :list, fn -> {:ok, [connected_session(connection)]} end)
    pid = start_health_file(path)
    check_now(pid)
    File.touch!(path, an_hour_ago)
    checked_at = System.os_time(:second)

    check_now(pid)

    assert File.stat!(path, time: :posix).mtime >= checked_at
  end

  # A connection counts from the second check that sees it, so one that
  # lives less than a check interval, as in a loop of reconnects Discord
  # closes, never does.
  test "does not refresh the health file on the first check that sees a connection", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "healthy")
    connection = :c.pid(0, 250, 0)

    stub(Bot.GatewaySessionsMock, :list, fn -> {:ok, [connected_session(connection)]} end)
    pid = start_health_file(path)

    check_now(pid)

    refute File.exists?(path)
  end

  # Every reconnect opens a new gun connection. The file is touched before
  # the second check, so that check is the one that removes it.
  test "does not refresh the health file when the connection changed since the previous check",
       %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")
    connection = :c.pid(0, 250, 0)
    next_connection = :c.pid(0, 251, 0)

    results =
      start_supervised!(
        {Agent,
         fn ->
           [{:ok, [connected_session(connection)]}, {:ok, [connected_session(next_connection)]}]
         end}
      )

    stub(Bot.GatewaySessionsMock, :list, fn ->
      Agent.get_and_update(results, fn [result | rest] -> {result, rest} end)
    end)

    pid = start_health_file(path)
    check_now(pid)
    File.touch!(path)

    check_now(pid)

    refute File.exists?(path)
  end

  # A session too busy to answer one check, such as one waiting for the
  # consumer, is still on the connection it was on: the read in between
  # does not make it start over.
  test "refreshes the health file when the connection is the same before and after a failed read",
       %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")
    connection = :c.pid(0, 250, 0)

    results =
      start_supervised!(
        {Agent,
         fn ->
           [
             {:ok, [connected_session(connection)]},
             {:error, :timeout},
             {:ok, [connected_session(connection)]}
           ]
         end}
      )

    stub(Bot.GatewaySessionsMock, :list, fn ->
      Agent.get_and_update(results, fn [result | rest] -> {result, rest} end)
    end)

    pid = start_health_file(path)

    capture_log(fn ->
      check_now(pid)
      check_now(pid)
      check_now(pid)
    end)

    assert File.exists?(path)
  end

  # The bot lost the gateway, or has not reached it yet.
  test "removes the health file when the gateway is not connected", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")

    stub(Bot.GatewaySessionsMock, :list, fn -> {:ok, []} end)
    pid = start_health_file(path)
    File.touch!(path)

    check_now(pid)

    refute File.exists?(path)
  end

  # For example while Nostrum's shard supervisor restarts, or when a session
  # is too busy to answer in time.
  test "removes the health file when the gateway sessions cannot be read", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")

    stub(Bot.GatewaySessionsMock, :list, fn -> {:error, :timeout} end)
    pid = start_health_file(path)
    File.touch!(path)

    capture_log(fn -> check_now(pid) end)

    refute File.exists?(path)
  end

  test "logs why the gateway sessions could not be read", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")
    expected_line = "[warning] Could not read the Discord gateway sessions: :timeout"

    stub(Bot.GatewaySessionsMock, :list, fn -> {:error, :timeout} end)
    pid = start_health_file(path)

    log = capture_log(fn -> check_now(pid) end)

    assert log =~ expected_line
  end

  # A session waiting in Nostrum's connection queue does not answer in
  # time, check after check, until its turn comes. The first warning says
  # why; the missing health file says it is still so.
  test "warns once while the gateway sessions cannot be read for the same reason", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "healthy")
    warning = "[warning] Could not read the Discord gateway sessions: :timeout"

    stub(Bot.GatewaySessionsMock, :list, fn -> {:error, :timeout} end)
    pid = start_health_file(path)

    log =
      capture_log(fn ->
        check_now(pid)
        check_now(pid)
      end)

    assert occurrences(log, warning) == 1
  end

  # For example a session that stops waiting in the queue while the shard
  # supervisor restarts: the new reason is news.
  test "warns again when the gateway sessions cannot be read for another reason", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "healthy")
    other_warning = "[warning] Could not read the Discord gateway sessions: :noproc"
    results = start_supervised!({Agent, fn -> [{:error, :timeout}, {:error, :noproc}] end})

    stub(Bot.GatewaySessionsMock, :list, fn ->
      Agent.get_and_update(results, fn [result | rest] -> {result, rest} end)
    end)

    pid = start_health_file(path)

    log =
      capture_log(fn ->
        check_now(pid)
        check_now(pid)
      end)

    assert occurrences(log, other_warning) == 1
  end

  # A new episode, for example the next reconnect after hours of working
  # reads, is news again.
  test "warns again when the same read error returns after the sessions were read", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "healthy")
    warning = "[warning] Could not read the Discord gateway sessions: :timeout"

    results =
      start_supervised!({Agent, fn -> [{:error, :timeout}, {:ok, []}, {:error, :timeout}] end})

    stub(Bot.GatewaySessionsMock, :list, fn ->
      Agent.get_and_update(results, fn [result | rest] -> {result, rest} end)
    end)

    pid = start_health_file(path)

    log =
      capture_log(fn ->
        check_now(pid)
        check_now(pid)
        check_now(pid)
      end)

    assert occurrences(log, warning) == 2
  end

  # Docker restarts a container whose bot crashed with the same file system,
  # /tmp included, and the bot is not connected until Nostrum reconnects.
  test "removes a health file left by an earlier run when it starts", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")

    File.touch!(path)
    start_health_file(path)

    refute File.exists?(path)
  end

  test "checks the gateway again every interval", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "healthy")
    short_interval = 1
    # Generous, so a loaded machine still schedules the checks in time; it
    # costs nothing while they arrive.
    check_wait_ms = 1_000
    test_pid = self()

    stub(Bot.GatewaySessionsMock, :list, fn ->
      send(test_pid, :checked)
      {:ok, []}
    end)

    start_supervised!(
      {HealthFile,
       path: path, interval: short_interval, gateway_sessions: Bot.GatewaySessionsMock}
    )

    assert_receive :checked, check_wait_ms
    assert_receive :checked, check_wait_ms
  end

  # A health file path that the bot's user cannot write, for example one
  # whose directory is missing or one that names a directory, must not take
  # the bot down with it. check_now/1 waits on the same process, so it
  # fails if the process crashed. Two checks, since a connection counts from
  # the second check that sees it.
  for {action, sessions, relative_path} <- [
        {"write", quote(do: [connected_session(:c.pid(0, 250, 0))]), "missing/healthy"},
        {"remove", quote(do: []), ""}
      ] do
    test "logs a failure to #{action} the health file and keeps running", %{tmp_dir: tmp_dir} do
      sessions = unquote(sessions)
      path = Path.join(tmp_dir, unquote(relative_path))
      expected_line = "[warning] Could not #{unquote(action)} the health file #{path}: "

      stub(Bot.GatewaySessionsMock, :list, fn -> {:ok, sessions} end)
      pid = start_health_file(path)

      log =
        capture_log(fn ->
          check_now(pid)
          check_now(pid)
        end)

      assert log =~ expected_line
    end
  end

  # The usual case while the bot connects or reconnects, checked every
  # interval, so a warning each time would bury real ones.
  test "logs nothing when the gateway is not connected and there is no health file", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "healthy")

    stub(Bot.GatewaySessionsMock, :list, fn -> {:ok, []} end)
    pid = start_health_file(path)

    log = capture_log(fn -> check_now(pid) end)

    assert log == ""
  end

  defp start_health_file(path) do
    start_supervised!(
      {HealthFile,
       path: path, interval: @no_timer_interval, gateway_sessions: Bot.GatewaySessionsMock}
    )
  end

  defp occurrences(log, line), do: length(String.split(log, line)) - 1

  # Runs one check and waits until the process has handled it.
  defp check_now(pid) do
    send(pid, :check)
    _state = :sys.get_state(pid)
    :ok
  end

  defp connected_session(connection) do
    now = DateTime.utc_now()

    ws_state = %WSState{
      shard_num: 0,
      conn: connection,
      heartbeat_interval: 41_250,
      last_heartbeat_send: now,
      last_heartbeat_ack: now
    }

    {:connected, ws_state}
  end
end
