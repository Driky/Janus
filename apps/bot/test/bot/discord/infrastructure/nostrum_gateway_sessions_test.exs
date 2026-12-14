defmodule Bot.Discord.Infrastructure.NostrumGatewaySessionsTest do
  # Not async: the stand-in for Nostrum's registry of bots is registered
  # under the real one's name, which NostrumGatewaySessions reads.
  use ExUnit.Case, async: false

  alias Bot.Discord.FakeShardSession
  alias Bot.Discord.Infrastructure.NostrumGatewaySessions
  alias Nostrum.Struct.WSState

  # Pins the Nostrum 0.11 process tree the walk relies on: the bot's
  # supervisor, registered in Nostrum.Bot.Registry under its name, has a
  # child Nostrum.Shard.Supervisor, with one Nostrum.Shard supervisor per
  # shard, each supervising that shard's session, beside a connector that
  # is no shard.
  test "returns the state of every shard's session" do
    connected = {:connected, %WSState{shard_num: 0, heartbeat_interval: 41_250}}
    reconnecting = {:connecting_ws, %WSState{shard_num: 1, heartbeat_interval: 41_250}}

    start_bot([connected, reconnecting])

    {:ok, sessions} = NostrumGatewaySessions.list()

    assert Enum.sort(sessions) == Enum.sort([connected, reconnecting])
  end

  # Nostrum has not started yet: its registry of bots is not running.
  test "says Nostrum is not running when its registry of bots is not" do
    assert NostrumGatewaySessions.list() == {:error, :nostrum_not_running}
  end

  # Nostrum runs, and the bot's supervisor has not registered yet, or is
  # restarting.
  test "says no bot is running when Nostrum's registry holds none" do
    start_supervised!({Registry, keys: :unique, name: Nostrum.Bot.Registry})

    assert NostrumGatewaySessions.list() == {:error, :no_bot_running}
  end

  # A session waiting in Nostrum's connection queue, on entering the
  # disconnected state, answers nothing until its turn comes.
  test "says why when a session does not answer in time" do
    state_timeout = 50

    start_bot([{:blocked, %WSState{shard_num: 0}}])

    assert {:error, {:timeout, _call}} = NostrumGatewaySessions.list(state_timeout)
  end

  # A bot as Nostrum.Bot is: a supervisor registered in Nostrum's registry
  # of bots under the bot's name, whose child Nostrum.Shard.Supervisor
  # supervises a connector and the shards, each a supervisor whose child
  # spec names the Nostrum.Shard module, by which the walk recognizes it,
  # under its shard number.
  defp start_bot(sessions) do
    start_supervised!({Registry, keys: :unique, name: Nostrum.Bot.Registry})

    shards =
      for {session, shard_num} <- Enum.with_index(sessions) do
        %{
          id: shard_num,
          start:
            {Supervisor, :start_link, [[{FakeShardSession, session}], [strategy: :one_for_all]]},
          type: :supervisor,
          modules: [Nostrum.Shard]
        }
      end

    connector = %{
      id: Nostrum.Shard.Connector,
      start: {Agent, :start_link, [fn -> nil end]}
    }

    shard_supervisor = %{
      id: Nostrum.Shard.Supervisor,
      start: {Supervisor, :start_link, [[connector | shards], [strategy: :one_for_one]]},
      type: :supervisor,
      modules: [Nostrum.Shard.Supervisor]
    }

    bot_name =
      {:via, Registry, {Nostrum.Bot.Registry, {:nostrum_bot, 1_578_564_390_074_974_320}, %{}}}

    start_supervised!(%{
      id: :bot,
      start:
        {Supervisor, :start_link, [[shard_supervisor], [strategy: :one_for_one, name: bot_name]]},
      type: :supervisor
    })

    :ok
  end
end
