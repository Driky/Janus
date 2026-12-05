defmodule Bot.Discord.Infrastructure.NostrumGatewaySessionsTest do
  # Not async: the stand-in for Nostrum's shard supervisor is registered
  # under the real one's name, which NostrumGatewaySessions reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.FakeShardSession
  alias Bot.Discord.Infrastructure.NostrumGatewaySessions
  alias Nostrum.Struct.WSState

  # Pins the Nostrum 0.10 process tree the walk relies on: a DynamicSupervisor
  # registered as Nostrum.Shard.Supervisor, with one Nostrum.Shard supervisor
  # per shard, each supervising that shard's session.
  test "returns the state of every shard's session" do
    connected = {:connected, %WSState{shard_num: 0, heartbeat_interval: 41_250}}
    reconnecting = {:connecting_ws, %WSState{shard_num: 1, heartbeat_interval: 41_250}}

    start_shard_supervisor()
    start_shard(connected)
    start_shard(reconnecting)

    {:ok, sessions} = NostrumGatewaySessions.list()

    assert Enum.sort(sessions) == Enum.sort([connected, reconnecting])
  end

  # Nostrum has not started yet, or its shard supervisor is restarting.
  test "says why when Nostrum's shard supervisor is not running" do
    assert {:error, {:noproc, _call}} = NostrumGatewaySessions.list()
  end

  # A session waiting in Nostrum's connection queue, on entering the
  # disconnected state, answers nothing until its turn comes.
  test "says why when a session does not answer in time" do
    state_timeout = 50

    start_shard_supervisor()
    start_shard({:blocked, %WSState{shard_num: 0}})

    assert {:error, {:timeout, _call}} = NostrumGatewaySessions.list(state_timeout)
  end

  defp start_shard_supervisor do
    start_supervised!({DynamicSupervisor, name: Nostrum.Shard.Supervisor, strategy: :one_for_one})
  end

  # A shard supervisor as Nostrum.Shard is: its child spec names the
  # Nostrum.Shard module, which is what the walk recognizes it by.
  defp start_shard(session) do
    shard_spec = %{
      id: Nostrum.Shard,
      start: {Supervisor, :start_link, [[{FakeShardSession, session}], [strategy: :one_for_all]]},
      type: :supervisor,
      modules: [Nostrum.Shard]
    }

    {:ok, _shard} = DynamicSupervisor.start_child(Nostrum.Shard.Supervisor, shard_spec)
    :ok
  end
end
