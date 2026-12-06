defmodule Bot.Discord.Infrastructure.DomainEventStreamSupervisorTest do
  # Not async: the handler supervisor runs under a fixed name.
  use ExUnit.Case, async: false

  import Mox

  alias Bot.Discord.Infrastructure.DomainEventHandlerSupervisor
  alias Bot.Discord.Infrastructure.DomainEventStream
  alias Bot.Discord.Infrastructure.DomainEventStreamSupervisor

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

  defp child(supervisor, id) do
    {^id, pid, _type, _modules} = List.keyfind(Supervisor.which_children(supervisor), id, 0)
    pid
  end
end
