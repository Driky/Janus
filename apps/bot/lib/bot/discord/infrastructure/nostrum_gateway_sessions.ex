defmodule Bot.Discord.Infrastructure.NostrumGatewaySessions do
  @moduledoc """
  `Bot.Discord.Infrastructure.GatewaySessions` read from Nostrum's process
  tree. Nostrum 0.11 has no public function that returns the sessions'
  state, so this walks the tree the way `Nostrum.Util.get_all_shard_latencies/0`
  does: the bot's supervisor, which `Nostrum.Bot.fetch_all_bots/0` gives,
  has a child `Nostrum.Shard.Supervisor`, which supervises one
  `Nostrum.Shard` supervisor per shard, which supervises that shard's
  session, a `:gen_statem` whose `:sys.get_state/2` is the name of its
  state and its `Nostrum.Struct.WSState`.

  The health file process is tested against a mock of the behaviour. This
  walk is tested against a stand-in for Nostrum's tree, since Nostrum does
  not run in tests, which pins the shape it relies on when Nostrum is
  upgraded.
  """

  @behaviour Bot.Discord.Infrastructure.GatewaySessions

  alias Bot.Discord.Infrastructure.GatewayHealth

  # A session answers within milliseconds, except while its state machine
  # blocks: on entering the disconnected state it waits for Nostrum's
  # connection queue, and on entering the connected state for the consumer,
  # up to 5 seconds. Shorter than the health file's check interval, so a
  # blocked session delays one check at most.
  @state_timeout :timer.seconds(5)

  @impl true
  def list, do: list(@state_timeout)

  @doc """
  `list/0`, waiting at most `state_timeout` milliseconds for each session
  to answer.
  """
  @spec list(timeout()) :: {:ok, [GatewayHealth.session()]} | {:error, term()}
  def list(state_timeout) do
    with {:ok, bot} <- running_bot() do
      sessions =
        bot
        |> Supervisor.which_children()
        |> Enum.flat_map(&shards/1)
        |> Enum.flat_map(&shard_sessions/1)
        |> Enum.map(&:sys.get_state(&1, state_timeout))

      {:ok, sessions}
    end
  catch
    # The bot's supervisor, the shard supervisor or a shard is restarting,
    # or a session did not answer in time.
    :exit, reason -> {:error, reason}
  end

  # The one bot this application runs (`Bot.Discord.Infrastructure.NostrumBot`).
  # Nostrum's registry of bots raises when it is not running, which is
  # Nostrum not started yet.
  defp running_bot do
    case Nostrum.Bot.fetch_all_bots() do
      [%{pid: bot} | _none_other] -> {:ok, bot}
      [] -> {:error, :no_bot_running}
    end
  rescue
    ArgumentError -> {:error, :nostrum_not_running}
  end

  # The children of the bot's shard supervisor: its shards, and a
  # connector, which `shard_sessions/1` leaves out.
  defp shards({Nostrum.Shard.Supervisor, shard_supervisor, _type, _modules})
       when is_pid(shard_supervisor),
       do: Supervisor.which_children(shard_supervisor)

  defp shards(_child), do: []

  defp shard_sessions({_id, shard, _type, [Nostrum.Shard]}) when is_pid(shard) do
    for {_id, session, _type, _modules} <- Supervisor.which_children(shard),
        is_pid(session),
        do: session
  end

  defp shard_sessions(_child), do: []
end
