defmodule Bot.Discord.Infrastructure.NostrumGatewaySessions do
  @moduledoc """
  `Bot.Discord.Infrastructure.GatewaySessions` read from Nostrum's process
  tree. Nostrum 0.10 has no public function that returns the sessions'
  state, so this walks the tree the way `Nostrum.Util.get_all_shard_latencies/0`
  does: `Nostrum.Shard.Supervisor` supervises one `Nostrum.Shard` supervisor
  per shard, which supervises that shard's session, a `:gen_statem` whose
  `:sys.get_state/2` is the name of its state and its
  `Nostrum.Struct.WSState`.

  Nostrum does not run in tests, so this module has none: the health file
  process is tested against a mock of the behaviour, and this walk against
  the real gateway (see "Health check" in the README).
  """

  @behaviour Bot.Discord.Infrastructure.GatewaySessions

  # A session answers within milliseconds, except while its state machine
  # blocks: on entering the disconnected state it waits for Nostrum's
  # connection queue, and on entering the connected state for the consumer,
  # up to 5 seconds. Shorter than the health file's check interval, so a
  # blocked session delays one check at most.
  @state_timeout :timer.seconds(5)

  @impl true
  def list do
    sessions =
      Nostrum.Shard.Supervisor
      |> DynamicSupervisor.which_children()
      |> Enum.flat_map(&shard_sessions/1)
      |> Enum.map(&:sys.get_state(&1, @state_timeout))

    {:ok, sessions}
  catch
    # The shard supervisor or a shard is restarting, or a session did not
    # answer in time.
    :exit, reason -> {:error, reason}
  end

  defp shard_sessions({_id, shard, _type, [Nostrum.Shard]}) when is_pid(shard) do
    for {_id, session, _type, _modules} <- Supervisor.which_children(shard),
        is_pid(session),
        do: session
  end

  defp shard_sessions(_child), do: []
end
