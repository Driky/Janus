defmodule Bot.Discord.Infrastructure.DomainEventStreamSupervisorTest do
  # Not async: the handler supervisor runs under a fixed name.
  use ExUnit.Case, async: false

  import Mox

  alias Bot.Discord.Infrastructure.DomainEventHandlerSupervisor
  alias Bot.Discord.Infrastructure.DomainEventStream
  alias Bot.Discord.Infrastructure.DomainEventStreamSupervisor
  alias Bot.Discord.Infrastructure.ServerClient

  # Long enough that the stream does not reconnect during a test.
  @never 60_000

  # How long the test waits for a process to go down and restart: generous,
  # so a loaded machine does not fail a test that only waits.
  @restart_wait 2_000

  # The stream hands its events to tasks of the handler supervisor, so it
  # must not outlive one that restarted.
  setup :set_mox_global

  @tag :capture_log
  test "restarts the stream when the handler supervisor restarts" do
    stub(Bot.StreamCheckpointsMock, :load_stream_checkpoint, fn _consumer, _connection ->
      {:ok, nil}
    end)

    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)

    supervisor =
      start_supervised!(
        {DomainEventStreamSupervisor,
         base_url: "http://localhost:#{port}",
         api_token: "test-bot-api-token-0123456789abcdef",
         handlers: [],
         handler_timeout: 1_000,
         retry: @never,
         min_delay: @never,
         max_backoff: @never,
         stall_timeout: @never,
         recent_event_ids: 100,
         max_pending_bytes: 1_048_576,
         consumer: "bot",
         checkpoints: Bot.StreamCheckpointsMock,
         checkpoint_retry: @never,
         parked_stream_messages: Bot.ParkedStreamMessagesMock,
         crash_restart_delay: 0}
      )

    stream = child(supervisor, DomainEventStream)
    stream_monitor = Process.monitor(stream)

    Process.exit(Process.whereis(DomainEventHandlerSupervisor), :kill)

    assert_receive {:DOWN, ^stream_monitor, :process, ^stream, _reason}, @restart_wait
    assert is_pid(child(supervisor, DomainEventStream))
    refute child(supervisor, DomainEventStream) == stream
  end

  # OTP counts restarts in whole seconds: a restart is refused when as many
  # restarts as the intensity allows have timestamps at most the period
  # before it. Crashes spaced by the delay must never get there, however
  # many stream messages crash in a row, or the bot stops while the server
  # parks them. Changing the intensity, the period or the delay alone
  # fails here.
  test "the configured crash restart delay spaces the stream's restarts out past its supervisor's intensity" do
    configured_delay = Application.fetch_env!(:bot, :domain_event_stream)[:crash_restart_delay]
    {:ok, {flags, _children}} = DomainEventStreamSupervisor.init([])
    restarts_counted = flags.intensity
    period_in_seconds = flags.period
    # Restarts spaced by whole seconds of the delay put the oldest one
    # counted more than the period before a new one.
    delay_in_whole_seconds = div(configured_delay, 1_000)

    assert restarts_counted * delay_in_whole_seconds > period_in_seconds
    assert DomainEventStreamSupervisor.min_crash_restart_delay() <= configured_delay
  end

  # A stop that reaches the stream while it reports a crash waits for the
  # report, the crash restart delay, and on a graceful stop the checkpoint
  # save: a shutdown time shorter than all three kills it before its
  # terminate/2 can save. Raising the delay or a timeout alone fails here.
  test "gives the stream a shutdown time past a crash report, the crash restart delay and a checkpoint save" do
    configured_delay = Application.fetch_env!(:bot, :domain_event_stream)[:crash_restart_delay]
    crash_report_timeout = ServerClient.stream_call_timeout()
    checkpoint_save_timeout = ServerClient.stream_call_timeout()
    worst_case = crash_report_timeout + configured_delay + checkpoint_save_timeout
    {:ok, {_flags, children}} = DomainEventStreamSupervisor.init([])
    stream_child = Enum.find(children, &(&1.id == DomainEventStream))

    assert stream_child.shutdown > worst_case
  end

  defp child(supervisor, id) do
    {^id, pid, _type, _modules} = List.keyfind(Supervisor.which_children(supervisor), id, 0)
    pid
  end
end
