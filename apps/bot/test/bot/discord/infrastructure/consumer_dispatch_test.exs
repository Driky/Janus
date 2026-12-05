defmodule Bot.Discord.Infrastructure.ConsumerDispatchTest do
  # Not async: the test sets the application environment, starts Nostrum's
  # global consumer group and adds a global logger handler.
  use ExUnit.Case, async: false

  @moduletag :capture_log

  import Mox

  alias Bot.Discord.Infrastructure.Consumer
  alias Nostrum.ConsumerGroup
  alias Nostrum.Struct.Event.PartialApplication
  alias Nostrum.Struct.Event.Ready
  alias Nostrum.Struct.Guild.UnavailableGuild
  alias Nostrum.Struct.User
  alias Nostrum.Struct.WSState

  # Forwards every log event to the test process, because the consumer handles
  # each event in a task of its own that the test cannot wait on directly.
  defmodule ForwardingLogHandler do
    @moduledoc false
    def log(event, %{config: %{test_pid: test_pid}}), do: send(test_pid, {:logged, event})
  end

  @handler_id :consumer_dispatch_test

  # The consumer handles the event in a process of its own, which a private
  # mock would not answer.
  setup :set_mox_global

  setup do
    stub(Bot.DiscordApiMock, :bulk_overwrite_guild_commands, fn _app, _guild, _commands ->
      {:ok, []}
    end)

    stub(Bot.DiscordApiMock, :fetch_application, fn -> {:error, :not_under_test} end)

    :ok = :logger.add_handler(@handler_id, ForwardingLogHandler, %{config: %{test_pid: self()}})

    on_exit(fn ->
      :logger.remove_handler(@handler_id)
      Application.delete_env(:bot, :test_guild_id)
    end)
  end

  test "logs readiness for a READY event dispatched through Nostrum's consumer group" do
    test_guild_id = 1_100_000_000_000_000_001
    bot_user = %User{username: "Janus", discriminator: "4821"}

    expected_message =
      "Discord bot ready as Janus#4821. Guilds: 1100000000000000001. " <>
        "Test guild 1100000000000000001 is among them."

    Application.put_env(:bot, :test_guild_id, test_guild_id)
    guild = %UnavailableGuild{id: test_guild_id, unavailable: true}
    application = %PartialApplication{id: 1_200_000_000_000_000_001, flags: 0}

    ready = %Ready{
      v: 10,
      user: bot_user,
      guilds: [guild],
      session_id: "session",
      shard: {0, 1},
      application: application
    }

    start_supervised!(ConsumerGroup)
    start_supervised!(Consumer)

    ConsumerGroup.dispatch({:READY, ready, %WSState{}})

    assert_receive {:logged, %{level: :info, msg: {:string, ^expected_message}}}
  end
end
